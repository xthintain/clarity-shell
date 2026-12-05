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
    // case-insensitively against the toplevel appId (exact or `.` boundary
    // prefix), so `thunar` catches `Thunar` without merging `code` and
    // `code-insiders`.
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

    // Screen object from the Dock instance that triggered the active hover
    // preview or context menu (used by DockPreview & DockMenu for multi-monitor).
    property var dockScreen: null

    // Live pinned list, rebuilt from ShellState.pinnedDockApps and mutated by
    // pinApp/unpinApp (which persist the full list back).
    property var pinnedApps: []
    property bool _pinsWriting: false

    // ---- validation & escaping helpers --------------------------------------
    function _isValidAddress(addr) {
        return /^0x[0-9a-fA-F]+$/.test(String(addr || ""));
    }

    function _toFullAddress(raw) {
        var s = String(raw || "").trim();
        if (s === "")
            return "";
        if (s.indexOf("0x") !== 0)
            s = "0x" + s;
        return root._isValidAddress(s) ? s : "";
    }

    function _escapeLua(s) {
        return String(s || "")
            .replace(/\\/g, "\\\\")
            .replace(/"/g, "\\\"")
            .replace(/\r/g, "\\r")
            .replace(/\n/g, "\\n");
    }

    function _isSafeBinName(s) {
        return /^[A-Za-z0-9._+-]+$/.test(String(s || ""));
    }

    function _isSafeExecToken(s) {
        return /^[A-Za-z0-9._\/:@%+=,-]+$/.test(String(s || ""));
    }

    function _isImeClass(cls) {
        var low = String(cls || "").trim().toLowerCase();
        return low === "fcitx" || low === "fcitx5" || low === "ibus-ui-gtk3";
    }

    function _stripDesktop(s) {
        var low = String(s || "").trim().toLowerCase();
        if (low.length > 8 && low.slice(-8) === ".desktop")
            return low.slice(0, -8);
        return low;
    }

    function _lastDnsSegment(s) {
        var clean = root._stripDesktop(s);
        var idx = clean.lastIndexOf(".");
        return idx >= 0 ? clean.slice(idx + 1) : clean;
    }

    // Unique identity key for every dock entry so dynamic `org.gnome.Terminal`
    // ("Terminal") never collides with built-in pinned "Terminal".
    function _appKey(app) {
        if (!app)
            return "";
        if (app.pinned === false)
            return "dyn:" + String(app.appId || app.name || "").toLowerCase();
        return "pinned:" + String(app.name || app.appId || "");
    }

    function appKey(app) {
        return root._appKey(app);
    }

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

    // Strict app-class matcher: exact match or `.`-delimited prefix match
    // (never bare substring/prefix, so `code` never merges `code-insiders` and
    // `st` never merges `steam`).
    function _matches(appId, app) {
        var id = String(appId || "").trim().toLowerCase();
        if (id === "" || !app || !app.match)
            return false;
        for (var i = 0; i < app.match.length; i++) {
            var m = String(app.match[i] || "").trim().toLowerCase();
            if (m === "")
                continue;
            if (id === m || id.indexOf(m + ".") === 0)
                return true;
        }
        return false;
    }

    // ---- serialized Hyprland dispatch queue ---------------------------------
    // Prevents rapid click-to-toggle commands from racing and reordering.
    property var _hyprQueue: []
    property int _mutationSeq: 0
    property int _pollStartSeq: 0

    Process {
        id: hyprQueueProc
        running: false
        onExited: function () {
            if (root._hyprQueue.length > 0)
                root._drainHyprQueue();
            else
                minRefreshTimer.restart();
        }
    }

    function _enqueueHypr(argv) {
        if (!argv || argv.length === 0)
            return;
        root._hyprQueue.push(argv);
        root._drainHyprQueue();
    }

    function _drainHyprQueue() {
        if (hyprQueueProc.running || root._hyprQueue.length === 0)
            return;
        var next = root._hyprQueue.shift();
        hyprQueueProc.command = next;
        hyprQueueProc.running = true;
    }

    // ---- pinning ------------------------------------------------------------
    function _resolvePinnedIconSource(iconName, appId, legacySource) {
        var iconStr = String(iconName || "").trim();
        var src = "";
        if (iconStr !== "") {
            src = Quickshell.iconPath(iconStr, true);
            if (src === "")
                src = Quickshell.iconPath(iconStr.toLowerCase(), true);
        }
        if (src === "" && appId && String(appId).trim() !== "")
            src = root.resolveIconForAppId(appId);
        if (src === "" && legacySource && String(legacySource).trim() !== "")
            src = String(legacySource);
        return src;
    }

    function _pinnedEntryFromStored(e) {
        if (!e || typeof e !== "object")
            return null;
        var appId = String(e.appId || "");
        var name = String(e.name || appId);
        if (name === "" && appId === "")
            return null;
        var iconName = String(e.icon || "");
        if (iconName === "" && appId !== "")
            iconName = root.resolveIconNameForAppId(appId);
        if (iconName === "")
            iconName = appId || name;
        return {
            name: name,
            cmd: String(e.cmd || appId),
            icon: iconName,
            iconSource: root._resolvePinnedIconSource(iconName, appId, e.iconSource),
            match: (e.match && e.match.length) ? e.match : [appId || name],
            appId: appId,
            pinned: true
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
    // truth once the user touches it. Persist icon names rather than volatile
    // resolved paths where possible.
    function _persistPinned() {
        var arr = [];
        for (var i = 0; i < root.pinnedApps.length; i++) {
            var a = root.pinnedApps[i];
            var iconName = String(a.icon || "");
            if (iconName === "" && a.appId)
                iconName = root.resolveIconNameForAppId(a.appId);
            arr.push({
                name: a.name,
                cmd: a.cmd,
                icon: iconName,
                appId: a.appId || "",
                match: a.match || []
            });
        }
        var json = JSON.stringify(arr);
        root._pinsTouched = true;
        root._pinsWriting = true;
        ShellState.pinnedDockApps = json;
        root._pinsWriting = false;
        Quickshell.execDetached(["sh", "-c",
            "mkdir -p \"$1\" && tmp=\"$2.tmp.$$\" && printf '%s' \"$3\" > \"$tmp\" && mv -f \"$tmp\" \"$2\"",
            "_", root._pinDir, root._pinPath, json]);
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
        var iconName = root.resolveIconNameForAppId(appId);
        if (iconName === "")
            iconName = String(app.icon || appId);
        root.pinnedApps = root.pinnedApps.concat([{
            name: String(app.name || appId),
            cmd: String(app.cmd || appId),
            icon: iconName,
            iconSource: String(app.iconSource || root.resolveIconForAppId(appId)),
            match: [appId],
            appId: appId,
            pinned: true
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

    // Launch a dock entry safely: NEVER pass untrusted appId/cmd through sh -c.
    // Dynamic and user-pinned entries launch via DesktopEntry.execute(); built-in
    // entries with explicit safe `cmd` launch directly via execDetached(argv).
    function launchApp(app) {
        if (!app)
            return false;
        if (app.appId && app.appId !== "") {
            var entry = root._desktopEntryFor(app.appId);
            if (entry) {
                entry.execute();
                return true;
            }
            if (app.cmd && app.cmd !== "" && app.cmd !== app.appId) {
                var alt = root._desktopEntryFor(app.cmd);
                if (alt) {
                    alt.execute();
                    return true;
                }
            }
            return false;
        }
        // Built-in pinned entry (no appId): prefer DesktopEntry if available or
        // execute explicit safe command directly without invoking a shell.
        var rawCmd = String(app.cmd || "").trim();
        if (rawCmd === "")
            return false;
        var parts = rawCmd.split(/\s+/);
        if (parts.length === 0 || !root._isSafeExecToken(parts[0]))
            return false;
        for (var i = 1; i < parts.length; i++) {
            if (!root._isSafeExecToken(parts[i]))
                return false;
        }
        Quickshell.execDetached(parts);
        return true;
    }

    // Toplevels belonging to one app across all workspaces (0 = not running).
    function windowsFor(app) {
        var out = [];
        var w = root.windows;
        for (var i = 0; i < w.length; i++) {
            if (root._matches(w[i].appId, app))
                out.push(w[i]);
        }
        return out;
    }

    // 1-to-1 matching from a list of Hyprland clients to Wayland toplevels.
    // Returns [{ toplevel, client }, ...] preserving candidate toplevel order.
    function toplevelsForClients(clients, candidates) {
        if (!clients || clients.length === 0 || !candidates || candidates.length === 0)
            return [];
        var usedClient = [];
        var usedTop = [];
        var matched = [];
        for (var u = 0; u < clients.length; u++)
            usedClient.push(false);
        for (var t0 = 0; t0 < candidates.length; t0++)
            usedTop.push(false);

        // Pass 1: exact class (case-insensitive) + exact title
        for (var i = 0; i < candidates.length; i++) {
            var top = candidates[i];
            if (!top)
                continue;
            var tApp = String(top.appId || "").toLowerCase();
            var tTitle = String(top.title || "");
            for (var j = 0; j < clients.length; j++) {
                if (usedClient[j])
                    continue;
                var c = clients[j];
                if (!c)
                    continue;
                if (String(c.class || "").toLowerCase() === tApp
                        && String(c.title || "") === tTitle) {
                    usedClient[j] = true;
                    usedTop[i] = true;
                    matched.push({ toplevel: top, client: c });
                    break;
                }
            }
        }

        // Pass 2: exact class (case-insensitive) for remaining entries
        for (var i2 = 0; i2 < candidates.length; i2++) {
            if (usedTop[i2])
                continue;
            var top2 = candidates[i2];
            if (!top2)
                continue;
            var tApp2 = String(top2.appId || "").toLowerCase();
            for (var j2 = 0; j2 < clients.length; j2++) {
                if (usedClient[j2])
                    continue;
                var c2 = clients[j2];
                if (!c2)
                    continue;
                if (String(c2.class || "").toLowerCase() === tApp2) {
                    usedClient[j2] = true;
                    usedTop[i2] = true;
                    matched.push({ toplevel: top2, client: c2 });
                    break;
                }
            }
        }

        var ordered = [];
        for (var m = 0; m < candidates.length; m++) {
            for (var k = 0; k < matched.length; k++) {
                if (matched[k].toplevel === candidates[m]) {
                    ordered.push(matched[k]);
                    break;
                }
            }
        }
        return ordered;
    }

    // Visible toplevels of `app` strictly on workspace `wsId`.
    function windowsForWorkspace(app, wsId) {
        if (!app || !wsId || wsId <= 0)
            return [];
        var wsClients = [];
        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (c && !c.minimized && c.workspaceId === wsId && root._matches(c.class, app))
                wsClients.push(c);
        }
        if (wsClients.length === 0)
            return [];
        var pairs = root.toplevelsForClients(wsClients, root.windowsFor(app));
        var out = [];
        for (var j = 0; j < pairs.length; j++)
            out.push(pairs[j].toplevel);
        return out;
    }

    // Windows parked on special:minimized. ToplevelManager drops hidden
    // toplevels, so without this the dock would lose the app icon entirely
    // after minimizing its last window — Windows/macOS keep the item and use a
    // click on it to restore the window.
    property var minimizedClients: []
    property var allClients: []
    property string _minimizedJson: ""
    property bool _clientsLoaded: false
    // Normalised addresses (no 0x prefix) of the windows currently parked on
    // special:minimized.
    property var _minimizedAddrs: ({})
    // Last known normal workspace id (> 0) for each window address so
    // minimized windows stay bound to their own workspace and never stack onto
    // another workspace when restored or clicked from elsewhere.
    property var _windowWs: ({})
    property string _windowWsJson: ""
    property bool _windowWsLoaded: false
    property bool _windowWsSaveQueued: false
    readonly property string _windowWsPath: Quickshell.statePath("clarity/window-ws.json")
    // Monotonic timestamps of when each address was moved to special:minimized
    // so restoreLastOnActiveWs() restores the true most-recently minimized window.
    property var _minimizedAt: ({})
    property int _minimizeSeq: 0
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

    function _recordWindowWs(addr, wsId) {
        var a = root._toFullAddress(addr);
        var w = Number(wsId);
        if (a === "" || isNaN(w) || w <= 0)
            return;
        if (root._windowWs[a] === w)
            return;
        root._windowWs[a] = w;
        root._persistWindowWs();
    }

    function _recordMinimizedAt(addr) {
        var a = root._toFullAddress(addr);
        if (a === "")
            return;
        root._minimizeSeq = root._minimizeSeq + 1;
        root._minimizedAt[a] = Date.now() * 1000 + (root._minimizeSeq % 1000);
    }

    function _loadWindowWs(text) {
        root._windowWsLoaded = true;
        var raw = String(text || "").trim();
        if (raw === "")
            return;
        var parsed;
        try { parsed = JSON.parse(raw); } catch (e) { return; }
        if (!parsed || typeof parsed !== "object")
            return;
        var changed = false;
        for (var k in parsed) {
            if (!root._isValidAddress(k))
                continue;
            var w = Number(parsed[k]);
            if (isNaN(w) || w <= 0)
                continue;
            if (!root._windowWs[k]) {
                root._windowWs[k] = w;
                changed = true;
            }
        }
        root._windowWsJson = JSON.stringify(root._windowWs);
        if (changed)
            root.refreshMinimized();
    }

    function _persistWindowWs() {
        if (!root._windowWsLoaded)
            return;
        var json = JSON.stringify(root._windowWs);
        if (json === root._windowWsJson)
            return;
        root._windowWsJson = json;
        windowWsSaveTimer.restart();
    }

    FileView {
        id: windowWsFile
        path: root._windowWsPath
        preload: true
        printErrors: false
        onLoaded: root._loadWindowWs(windowWsFile.text())
        onLoadFailed: function () { root._windowWsLoaded = true; }
    }

    Timer {
        id: windowWsSaveTimer
        interval: 250
        repeat: false
        onTriggered: root._flushWindowWsSave()
    }

    Process {
        id: windowWsSaver
        running: false
        onExited: function () {
            if (root._windowWsSaveQueued) {
                root._windowWsSaveQueued = false;
                root._flushWindowWsSave();
            }
        }
    }

    function _flushWindowWsSave() {
        if (windowWsSaver.running) {
            root._windowWsSaveQueued = true;
            return;
        }
        windowWsSaver.command = ["sh", "-c",
            "mkdir -p \"$1\" && tmp=\"$2.tmp.$$\" && printf '%s' \"$3\" > \"$tmp\" && mv -f \"$tmp\" \"$2\"",
            "_", root._pinDir, root._windowWsPath, root._windowWsJson];
        windowWsSaver.running = true;
    }

    function _applyMinimizedClients(code, text) {
        if (code !== 0)
            return;
        // Ignore stale snapshots that started before an optimistic mutation or
        // while Hyprland dispatches are still draining in the queue.
        if (root._pollStartSeq !== root._mutationSeq
                || hyprQueueProc.running || root._hyprQueue.length > 0) {
            minRefreshTimer.restart();
            return;
        }
        var all;
        try { all = JSON.parse(String(text || "")); } catch (e) { return; }
        if (!all || all.length === undefined)
            return;
        var out = [];
        var allList = [];
        var addrs = {};
        var liveAddrs = {};
        var minLive = {};
        for (var i = 0; i < all.length; i++) {
            var c = all[i];
            if (!c || !root._isValidAddress(c.address))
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
            minLive[c.address] = true;
            if (!root._minimizedAt[c.address])
                root._recordMinimizedAt(c.address);
            out.push({ address: c.address, class: c.class, title: c.title, origWs: origWs });
            var a = root._normalizedAddress(c.address);
            if (a !== "")
                addrs[a] = true;
        }
        // Drop closed window addresses from _windowWs and non-minimized from _minimizedAt.
        var nextWs = {};
        for (var k in root._windowWs) {
            if (liveAddrs[k])
                nextWs[k] = root._windowWs[k];
        }
        root._windowWs = nextWs;
        root._persistWindowWs();

        var nextMinAt = {};
        for (var mk in root._minimizedAt) {
            if (minLive[mk])
                nextMinAt[mk] = root._minimizedAt[mk];
        }
        root._minimizedAt = nextMinAt;

        root._clientsLoaded = true;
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
    // Synchronously capture addr -> wsId from openwindow / movewindowv2 BEFORE
    // the 40ms poll so rapid minimize never loses origWs.
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            var name = String(event.name || "");
            var data = String(event.data || "");
            var relevant = false;
            var settle = false;
            if (name === "openwindow") {
                relevant = true;
                var oParts = data.split(",");
                if (oParts.length >= 2) {
                    var oAddr = root._toFullAddress(oParts[0]);
                    var oWsStr = String(oParts[1] || "").trim();
                    if (oAddr !== "" && oWsStr.indexOf("special:") !== 0 && /^[1-9][0-9]*$/.test(oWsStr))
                        root._recordWindowWs(oAddr, parseInt(oWsStr, 10));
                }
            } else if (name === "movewindowv2") {
                relevant = true;
                settle = data.indexOf("special:minimized") !== -1
                      || root._eventWindowIsMinimized(data);
                var m2Parts = data.split(",");
                if (m2Parts.length >= 3) {
                    var m2Addr = root._toFullAddress(m2Parts[0]);
                    var m2WsId = parseInt(m2Parts[1], 10);
                    var m2WsName = String(m2Parts[2] || "").trim();
                    if (m2Addr !== "") {
                        if (m2WsName === "special:minimized") {
                            root._recordMinimizedAt(m2Addr);
                        } else if (!isNaN(m2WsId) && m2WsId > 0 && m2WsName.indexOf("special:") !== 0) {
                            root._recordWindowWs(m2Addr, m2WsId);
                            delete root._minimizedAt[m2Addr];
                        }
                    }
                }
            } else if (name === "movewindow") {
                relevant = true;
                settle = data.indexOf("special:minimized") !== -1
                      || root._eventWindowIsMinimized(data);
                var mParts = data.split(",");
                if (mParts.length >= 2) {
                    var mAddr = root._toFullAddress(mParts[0]);
                    var mWsStr = String(mParts[1] || "").trim();
                    if (mAddr !== "") {
                        if (mWsStr === "special:minimized") {
                            root._recordMinimizedAt(mAddr);
                        } else if (/^[1-9][0-9]*$/.test(mWsStr)) {
                            root._recordWindowWs(mAddr, parseInt(mWsStr, 10));
                            delete root._minimizedAt[mAddr];
                        }
                    }
                }
            } else if (name === "closewindow" || name === "destroywindow") {
                relevant = true;
                settle = data.indexOf("special:minimized") !== -1
                      || root._eventWindowIsMinimized(data);
                var cAddr = root._toFullAddress(data.split(",")[0]);
                if (cAddr !== "")
                    delete root._minimizedAt[cAddr];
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
        function onFocusedWorkspaceChanged() {
            root.syncPreview();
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
        root._pollStartSeq = root._mutationSeq;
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

    function hasVisibleOnActiveWs(app) {
        if (!app)
            return false;
        var curWs = root.activeWorkspaceId();
        if (curWs <= 0)
            return false;
        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (c && !c.minimized && c.workspaceId === curWs && root._matches(c.class, app))
                return true;
        }
        return false;
    }

    function isRunning(app) {
        if (!app)
            return false;
        return root.windowsFor(app).length > 0
            || root.minimizedFor(app) !== null
            || root._wasJustMinimized(app, 0);
    }

    function isFocused(app) {
        var w = root.windowsFor(app);
        for (var i = 0; i < w.length; i++) {
            if (w[i].activated)
                return true;
        }
        return false;
    }

    function isFocusedOnWorkspace(app, wsId) {
        var w = root.windowsForWorkspace(app, wsId);
        for (var i = 0; i < w.length; i++) {
            if (w[i].activated)
                return true;
        }
        return false;
    }

    // Multi-pass DesktopEntry resolution:
    //   1. exact id / startupClass / name
    //   2. stripped `.desktop` exact id / startupClass
    //   3. reverse-DNS last segment exact match
    // No bidirectional substring `indexOf` hijacking.
    function _desktopEntryFor(appId) {
        var low = String(appId || "").trim().toLowerCase();
        if (low === "" || !DesktopEntries || !DesktopEntries.applications || !DesktopEntries.applications.values)
            return null;
        var clean = root._stripDesktop(low);
        var seg = root._lastDnsSegment(clean);
        var vals = DesktopEntries.applications.values;

        // Pass 1: exact id / startupClass / name
        for (var i = 0; i < vals.length; i++) {
            var e = vals[i];
            if (!e)
                continue;
            var eid = String(e.id || "").trim().toLowerCase();
            var sc = String(e.startupClass || "").trim().toLowerCase();
            var nm = String(e.name || "").trim().toLowerCase();
            if (eid === low || sc === low || nm === low)
                return e;
        }

        // Pass 2: stripped .desktop exact match
        for (var j = 0; j < vals.length; j++) {
            var e2 = vals[j];
            if (!e2)
                continue;
            var eid2 = root._stripDesktop(e2.id);
            var sc2 = root._stripDesktop(e2.startupClass);
            if (eid2 === clean || (sc2 !== "" && sc2 === clean))
                return e2;
        }

        // Pass 3: reverse-DNS last segment exact match
        if (seg !== "") {
            for (var k = 0; k < vals.length; k++) {
                var e3 = vals[k];
                if (!e3)
                    continue;
                var eid3 = root._stripDesktop(e3.id);
                var eSeg = root._lastDnsSegment(eid3);
                var sc3 = root._stripDesktop(e3.startupClass);
                var scSeg = root._lastDnsSegment(sc3);
                var nm3 = String(e3.name || "").trim().toLowerCase();
                if (eSeg === seg || (scSeg !== "" && scSeg === seg) || nm3 === seg)
                    return e3;
            }
        }
        return null;
    }

    function resolveIconNameForAppId(appId) {
        var raw = String(appId || "").trim();
        if (raw === "")
            return "";
        var entry = root._desktopEntryFor(raw);
        if (entry && entry.icon && String(entry.icon).trim() !== "")
            return String(entry.icon).trim();
        return raw;
    }

    // Resolve a running appId to a real icon URL via Quickshell icon theme or
    // multi-pass DesktopEntries lookup (no arbitrary substring hijacking).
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

        var entry = root._desktopEntryFor(raw);
        if (entry && entry.icon) {
            var ep = Quickshell.iconPath(String(entry.icon), true);
            if (ep !== "")
                return ep;
        }

        var seg = root._lastDnsSegment(raw);
        if (seg !== "" && seg !== low) {
            var segPath = Quickshell.iconPath(seg, true);
            if (segPath !== "")
                return segPath;
        }
        return "";
    }

    function refreshIcons() {
        var pinnedChanged = false;
        var nextPinned = [];
        for (var i = 0; i < root.pinnedApps.length; i++) {
            var p = root.pinnedApps[i];
            var curSrc = String(p.iconSource || "");
            if (curSrc === "" && p.appId) {
                var resolved = root._resolvePinnedIconSource(p.icon, p.appId, "");
                if (resolved !== "") {
                    var iconName = root.resolveIconNameForAppId(p.appId);
                    nextPinned.push({
                        name: p.name,
                        cmd: p.cmd,
                        icon: iconName || p.icon,
                        iconSource: resolved,
                        match: p.match,
                        appId: p.appId,
                        pinned: true
                    });
                    pinnedChanged = true;
                    continue;
                }
            }
            nextPinned.push(p);
        }
        if (pinnedChanged)
            root.pinnedApps = nextPinned;
        root.refreshDynamicApps();
    }

    Connections {
        target: DesktopEntries
        function onApplicationsChanged() { root.refreshIcons(); }
    }

    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { root.refreshIcons(); }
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
        var iconName = root.resolveIconNameForAppId(appId);
        return {
            name: shortName,
            appId: appId,
            cmd: appId,
            icon: iconName || appId,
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
            if (root._isImeClass(appId))
                return;
            var key = appId.toLowerCase();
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
        // Keep freshly minimized single-window apps alive during the ~60ms
        // window between toplevel hide and compositor settle.
        var now = Date.now();
        for (var pk in root._pendingMinimizeUntil) {
            var pe = root._pendingMinimizeUntil[pk];
            if (pe && now < pe.until && pe.classes) {
                for (var ci = 0; ci < pe.classes.length; ci++)
                    consider(pe.classes[ci]);
            }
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
        // Same identities in the same order (and no newly resolved icon) ->
        // keep the existing array so the dynamic Repeater does not recreate
        // its delegates (which resets hover state and replays animations).
        var same = out.length === root.unpinnedRunningApps.length;
        if (same) {
            for (var q = 0; q < out.length; q++) {
                if (String(out[q].appId) !== String(root.unpinnedRunningApps[q].appId)
                        || String(out[q].iconSource || "") !== String(root.unpinnedRunningApps[q].iconSource || "")) {
                    same = false;
                    break;
                }
            }
        }
        if (!same)
            root.unpinnedRunningApps = out;
    }

    onWindowsChanged: {
        root.refreshDynamicApps();
        root.syncPreview();
    }
    onMinimizedClientsChanged: root.refreshDynamicApps()
    onAllClientsChanged: root.syncPreview()

    // _loadPinned() ends with refreshDynamicApps(), so one handler covers both.
    Component.onCompleted: {
        root._loadPinned();
        pinLoader.running = true;
    }

    function appByKey(keyOrName) {
        var q = String(keyOrName || "");
        if (q === "")
            return null;
        var p = root.pinnedApps;
        var u = root.unpinnedRunningApps;
        if (q.indexOf("pinned:") === 0) {
            for (var i = 0; i < p.length; i++) {
                if (root._appKey(p[i]) === q)
                    return p[i];
            }
            return null;
        }
        if (q.indexOf("dyn:") === 0) {
            for (var j = 0; j < u.length; j++) {
                if (root._appKey(u[j]) === q)
                    return u[j];
            }
            return null;
        }
        // Bare name / appId lookup (used by IPC).
        for (var pi = 0; pi < p.length; pi++) {
            if (p[pi].name === q || (p[pi].appId && p[pi].appId === q))
                return p[pi];
        }
        for (var ui = 0; ui < u.length; ui++) {
            if (u[ui].appId === q || u[ui].name === q)
                return u[ui];
        }
        return null;
    }

    function appByName(name) {
        return root.appByKey(name);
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
    property string hoveredKey: ""
    property string hoveredName: ""
    property string previewKey: ""
    property string previewName: ""
    property var previewApp: null
    // Set by a dock click: keep the hover preview closed until the pointer
    // leaves the icon (macOS hides previews after a click).
    property bool previewSuppressed: false
    property var previewWindows: []
    // When an app only exists on another workspace, show a clean indicator
    // card instead of cross-workspace thumbnails; clicking switches workspace only.
    property int previewOtherWs: 0
    property int previewOtherCount: 0
    // Screen-space centre of the hovered dock icon; the preview panel centres
    // itself on it (clamped to the screen).
    property real anchorCenter: 0
    // Last cursor sample: true while the pointer is over the dock slot, the
    // travel corridor between the slot and the card, or the card itself.
    property bool previewCursorKeep: false

    function setHovered(app, hovered) {
        var k = root._appKey(app);
        if (hovered) {
            root.hoveredKey = k;
            root.hoveredName = app ? String(app.name || "") : "";
        } else if (root.hoveredKey === k) {
            root.hoveredKey = "";
            root.hoveredName = "";
        }
    }

    function suppressPreview() {
        root.previewSuppressed = true;
        root.clearPreview();
    }

    function _computePreviewData(app) {
        var curWs = root.activeWorkspaceId();
        var activeWins = curWs > 0 ? root.windowsForWorkspace(app, curWs) : [];
        if (activeWins.length > 0)
            return { wins: activeWins, otherWs: 0, otherCount: 0 };

        // No visible windows on the active workspace; check if app exists on
        // another workspace (visible or minimized).
        var otherWs = 0;
        var otherCount = 0;
        var firstVisibleWs = 0;
        var firstMinWs = 0;
        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (!c || !root._matches(c.class, app))
                continue;
            var cWs = c.minimized ? c.origWs : c.workspaceId;
            if (cWs > 0 && cWs !== curWs) {
                otherCount += 1;
                if (!c.minimized && firstVisibleWs === 0)
                    firstVisibleWs = cWs;
                else if (c.minimized && firstMinWs === 0)
                    firstMinWs = cWs;
            }
        }
        otherWs = firstVisibleWs > 0 ? firstVisibleWs : firstMinWs;
        return { wins: [], otherWs: otherWs, otherCount: otherCount };
    }

    function requestPreview(keyOrName, center) {
        // The context menu owns the area above the dock: no hover thumbnail
        // may appear while it is open.
        if (root.previewSuppressed || root.menuKey !== "")
            return false;
        var app = root.appByKey(keyOrName);
        if (!app) {
            root.clearPreview();
            return false;
        }
        var data = root._computePreviewData(app);
        if (data.wins.length === 0 && data.otherWs <= 0) {
            root.clearPreview();
            return false;
        }
        root.previewKey = root._appKey(app);
        root.previewName = String(app.name || "");
        root.previewApp = app;
        root.previewWindows = data.wins;
        root.previewOtherWs = data.otherWs;
        root.previewOtherCount = data.otherCount;
        root.anchorCenter = center;
        return true;
    }

    function syncPreview() {
        if (root.previewKey === "")
            return;
        var app = root.appByKey(root.previewKey);
        if (!app) {
            root.clearPreview();
            return;
        }
        var data = root._computePreviewData(app);
        if (data.wins.length === 0 && data.otherWs <= 0) {
            root.clearPreview();
            return;
        }
        root.previewApp = app;
        root.previewWindows = data.wins;
        root.previewOtherWs = data.otherWs;
        root.previewOtherCount = data.otherCount;
    }

    Timer {
        id: previewHideTimer
        interval: 220
        repeat: false
        onTriggered: {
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
        root.previewKey = "";
        root.previewName = "";
        root.previewApp = null;
        root.previewWindows = [];
        root.previewOtherWs = 0;
        root.previewOtherCount = 0;
    }

    // Focus a window on the active workspace without moving the pointer.
    function activateWindow(t) {
        if (!t)
            return false;
        var curWs = root.activeWorkspaceId();
        var matchedAddr = "";
        if (curWs > 0) {
            var wsClients = [];
            for (var i = 0; i < root.allClients.length; i++) {
                var c = root.allClients[i];
                if (c && !c.minimized && c.workspaceId === curWs && root._isValidAddress(c.address))
                    wsClients.push(c);
            }
            var pairs = root.toplevelsForClients(wsClients, [t]);
            if (pairs.length > 0 && pairs[0].client && root._isValidAddress(pairs[0].client.address))
                matchedAddr = pairs[0].client.address;
        }
        try {
            t.activate();
            if (matchedAddr !== "")
                root.raiseAddress(matchedAddr);
            return true;
        } catch (e) {
        }
        if (matchedAddr !== "")
            return root.focusAddress(matchedAddr);
        var appId = String(t.appId || "");
        if (appId === "")
            return false;
        root._enqueueHypr(["hyprctl", "dispatch",
            "hl.dsp.focus({window = \"class:" + root._escapeLua(appId) + "\"})"]);
        return true;
    }

    // ---- optimistic state helpers -------------------------------------------
    function _optimisticMarkMinimized(addrs, ws) {
        root._mutationSeq = root._mutationSeq + 1;
        var addrSet = {};
        for (var i = 0; i < addrs.length; i++)
            addrSet[addrs[i]] = true;

        var nextAll = [];
        var newlyMin = [];
        for (var j = 0; j < root.allClients.length; j++) {
            var c = root.allClients[j];
            if (c && addrSet[c.address]) {
                var updated = {
                    address: c.address,
                    class: c.class,
                    title: c.title,
                    workspaceId: 0,
                    workspaceName: "special:minimized",
                    minimized: true,
                    origWs: ws
                };
                nextAll.push(updated);
                newlyMin.push({
                    address: c.address,
                    class: c.class,
                    title: c.title,
                    origWs: ws
                });
            } else {
                nextAll.push(c);
            }
        }
        root.allClients = nextAll;

        var nextMin = [];
        var nextAddrs = {};
        for (var k = 0; k < root.minimizedClients.length; k++) {
            var mc = root.minimizedClients[k];
            if (mc && !addrSet[mc.address]) {
                nextMin.push(mc);
                var na = root._normalizedAddress(mc.address);
                if (na !== "")
                    nextAddrs[na] = true;
            }
        }
        for (var n = 0; n < newlyMin.length; n++) {
            nextMin.push(newlyMin[n]);
            var na2 = root._normalizedAddress(newlyMin[n].address);
            if (na2 !== "")
                nextAddrs[na2] = true;
        }
        root._minimizedJson = JSON.stringify(nextMin);
        root.minimizedClients = nextMin;
        root._minimizedAddrs = nextAddrs;
    }

    function _optimisticMarkRestored(addrs, ws) {
        root._mutationSeq = root._mutationSeq + 1;
        var addrSet = {};
        for (var i = 0; i < addrs.length; i++) {
            addrSet[addrs[i]] = true;
            delete root._minimizedAt[addrs[i]];
            if (ws > 0)
                root._recordWindowWs(addrs[i], ws);
        }

        var nextAll = [];
        for (var j = 0; j < root.allClients.length; j++) {
            var c = root.allClients[j];
            if (c && addrSet[c.address]) {
                nextAll.push({
                    address: c.address,
                    class: c.class,
                    title: c.title,
                    workspaceId: ws,
                    workspaceName: String(ws),
                    minimized: false,
                    origWs: ws
                });
            } else {
                nextAll.push(c);
            }
        }
        root.allClients = nextAll;

        var kept = [];
        var keptAddrs = {};
        for (var k = 0; k < root.minimizedClients.length; k++) {
            var mc = root.minimizedClients[k];
            if (mc && !addrSet[mc.address]) {
                kept.push(mc);
                var na = root._normalizedAddress(mc.address);
                if (na !== "")
                    keptAddrs[na] = true;
            }
        }
        root._minimizedJson = JSON.stringify(kept);
        root.minimizedClients = kept;
        root._minimizedAddrs = keptAddrs;
    }

    // Restore one window from special:minimized to its original (or active)
    // normal workspace.
    property string lastRestoreCmd: ""

    function restoreMinimized(addr) {
        if (!root._isValidAddress(addr))
            return false;
        var origWs = root._windowWs[addr] || 0;
        var targetWs = origWs > 0 ? Number(origWs) : root.activeWorkspaceId();
        if (targetWs <= 0)
            return false;
        var cmd = "hyprctl dispatch \"hl.dsp.focus({workspace = \\\"" + targetWs + "\\\"})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.window.move({window = \\\"address:" + addr + "\\\", "
            + "workspace = \\\"" + targetWs + "\\\", follow = false})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.focus({window = \\\"address:" + addr + "\\\"})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.window.alter_zorder({window = \\\"address:" + addr + "\\\", "
            + "mode = \\\"top\\\"})\" >/dev/null";
        root.lastRestoreCmd = cmd;
        root._enqueueHypr(["sh", "-c", cmd]);
        root._optimisticMarkRestored([addr], targetWs);
        minRefreshTimer.restart();
        return true;
    }

    // Restore ONLY the most recently minimized window belonging to the active
    // workspace (CMD+Shift+M via Ipc.qml dock.restoreLastOnActiveWs).
    function restoreLastOnActiveWs() {
        var curWs = root.activeWorkspaceId();
        if (curWs <= 0)
            return false;
        var best = null;
        var bestTs = -1;
        // Pass 1: windows whose origWs explicitly matches active workspace.
        for (var i = 0; i < root.minimizedClients.length; i++) {
            var m = root.minimizedClients[i];
            if (!m || !root._isValidAddress(m.address) || m.origWs !== curWs)
                continue;
            var ts = root._minimizedAt[m.address] || 0;
            if (best === null || ts >= bestTs) {
                best = m;
                bestTs = ts;
            }
        }
        // Pass 2: fallback for minimized windows with unknown origWs (<= 0).
        if (!best) {
            for (var j = 0; j < root.minimizedClients.length; j++) {
                var m2 = root.minimizedClients[j];
                if (!m2 || !root._isValidAddress(m2.address) || m2.origWs > 0)
                    continue;
                var ts2 = root._minimizedAt[m2.address] || 0;
                if (best === null || ts2 >= bestTs) {
                    best = m2;
                    bestTs = ts2;
                }
            }
        }
        if (!best)
            return false;

        var addr = best.address;
        var bestCls = String(best.class || "").toLowerCase();
        if (bestCls !== "") {
            for (var pk in root._pendingMinimizeUntil) {
                var pe = root._pendingMinimizeUntil[pk];
                if (!pe || !pe.classes)
                    continue;
                for (var ci = 0; ci < pe.classes.length; ci++) {
                    if (String(pe.classes[ci] || "").toLowerCase() === bestCls) {
                        delete root._pendingMinimizeUntil[pk];
                        break;
                    }
                }
            }
        }
        var cmd = "hyprctl dispatch \"hl.dsp.window.move({window = \\\"address:" + addr + "\\\", "
            + "workspace = \\\"" + curWs + "\\\", follow = false})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.focus({window = \\\"address:" + addr + "\\\"})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.window.alter_zorder({window = \\\"address:" + addr + "\\\", "
            + "mode = \\\"top\\\"})\" >/dev/null";
        root.lastRestoreCmd = cmd;
        root._enqueueHypr(["sh", "-c", cmd]);
        root._optimisticMarkRestored([addr], curWs);
        minRefreshTimer.restart();
        return true;
    }

    // Track recent minimizeAll() calls by app key + workspace so rapid
    // click-to-toggle on the same workspace still restores immediately and
    // single-window apps never flash off the dock during the ~60ms settle.
    property var _pendingMinimizeUntil: ({})

    function _wasJustMinimized(app, wsId) {
        var key = root._appKey(app);
        if (key === "")
            return false;
        var entry = root._pendingMinimizeUntil[key];
        if (!entry || Date.now() >= entry.until)
            return false;
        return !wsId || wsId <= 0 || entry.ws <= 0 || entry.ws === wsId;
    }

    function _clearPendingMinimize(app) {
        var key = root._appKey(app);
        if (key !== "" && root._pendingMinimizeUntil[key])
            delete root._pendingMinimizeUntil[key];
    }

    // Restore minimized windows of `app` strictly onto `targetWs` (never
    // pulling minimized windows that belong to a different workspace).
    function restoreAllMinimized(app, targetWs) {
        if (!app)
            return false;
        root._clearPendingMinimize(app);
        var ws = (targetWs && targetWs > 0) ? Number(targetWs) : root.activeWorkspaceId();
        if (ws <= 0)
            return false;
        var addrs = [];
        for (var i = 0; i < root.minimizedClients.length; i++) {
            var m = root.minimizedClients[i];
            if (!m || !root._isValidAddress(m.address) || !root._matches(m.class, app))
                continue;
            if (m.origWs > 0 && m.origWs !== ws)
                continue;
            addrs.push(m.address);
        }
        if (addrs.length === 0)
            return false;

        var lines = [];
        for (var j = 0; j < addrs.length; j++) {
            var a = addrs[j];
            lines.push("hyprctl dispatch \"hl.dsp.window.move({window = \\\"address:" + a + "\\\", "
                + "workspace = \\\"" + ws + "\\\", follow = false})\" >/dev/null");
        }
        var last = addrs[addrs.length - 1];
        lines.push("hyprctl dispatch \"hl.dsp.focus({window = \\\"address:" + last + "\\\"})\" >/dev/null");
        lines.push("hyprctl dispatch \"hl.dsp.window.alter_zorder({window = \\\"address:" + last + "\\\", "
            + "mode = \\\"top\\\"})\" >/dev/null");
        var cmd = lines.join("; ");
        root.lastRestoreCmd = cmd;
        root._enqueueHypr(["sh", "-c", cmd]);

        // Optimistically update BOTH allClients and minimizedClients so a rapid
        // follow-up click sees consistent state without waiting on async poll.
        root._optimisticMarkRestored(addrs, ws);
        minRefreshTimer.restart();
        return true;
    }

    // Raise a specific window without warping the cursor.
    function raiseAddress(addr) {
        if (!root._isValidAddress(addr))
            return false;
        root._enqueueHypr(["hyprctl", "dispatch",
            "hl.dsp.window.alter_zorder({window = \"address:" + addr + "\", mode = \"top\"})"]);
        return true;
    }

    // Focus and raise a specific window on the current workspace.
    function focusAddress(addr) {
        if (!root._isValidAddress(addr))
            return false;
        var cmd = "hyprctl dispatch \"hl.dsp.focus({window = \\\"address:" + addr + "\\\"})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.window.alter_zorder({window = \\\"address:" + addr + "\\\", "
            + "mode = \\\"top\\\"})\" >/dev/null";
        root._enqueueHypr(["sh", "-c", cmd]);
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
        // Bail out safely when active workspace is unknown instead of
        // misclassifying windows from other workspaces as current.
        if (curWs <= 0)
            return false;
        var onCurVisible = [];
        var onCurMin = [];
        var otherVisible = [];
        var otherMin = [];

        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (!c || !root._matches(c.class, app))
                continue;
            if (c.minimized) {
                if (c.origWs <= 0 || c.origWs === curWs)
                    onCurMin.push(c);
                else
                    otherMin.push(c);
            } else if (c.workspaceId > 0) {
                if (c.workspaceId === curWs)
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
            var targetWs = otherVisible.length > 0 ? Number(otherVisible[0].workspaceId) : Number(otherMin[0].origWs);
            if (isNaN(targetWs) || targetWs <= 0)
                return false;
            root._enqueueHypr(["hyprctl", "dispatch",
                "hl.dsp.focus({workspace = \"" + targetWs + "\"})"]);
            return true;
        }

        // Same workspace: normal Windows-style toggle loop.
        if (root._wasJustMinimized(app, curWs)
                || (onCurVisible.length === 0 && onCurMin.length > 0))
            return root.restoreAllMinimized(app, curWs);
        if (onCurVisible.length > 0) {
            if (root.isFocusedOnWorkspace(app, curWs))
                return root.minimizeAll(app, curWs);
            return root.focusAddress(onCurVisible[0].address);
        }

        // Fallback only before initial allClients poll has completed.
        if (!root._clientsLoaded) {
            var w = root.windowsFor(app);
            var m = root.minimizedFor(app);
            if (m && w.length <= root.minimizedCountFor(app))
                return root.restoreAllMinimized(app, curWs);
            if (w.length > 0)
                return root.activateWindow(w[0]);
            if (m)
                return root.restoreAllMinimized(app, curWs);
        }
        return false;
    }

    // ---- context menu -------------------------------------------------------
    // A right-click on a dock slot opens a self-drawn menu in its own layer
    // surface (panels/DockMenu.qml). Coordinates are screen-space, the menu
    // clamps itself to the monitor.
    property string menuKey: ""
    property string menuName: ""
    property real menuX: 0
    property real menuY: 0

    function openMenu(keyOrName, x, y) {
        var app = root.appByKey(keyOrName);
        if (!app)
            return false;
        root.clearPreview();
        root.previewSuppressed = true;
        // Coordinates first: menuName/menuKey make the popup "ready", and it
        // latches its position at that moment.
        root.menuX = x;
        root.menuY = y;
        root.menuKey = root._appKey(app);
        root.menuName = String(app.name || "");
        return true;
    }

    function closeMenu() {
        root.menuKey = "";
        root.menuName = "";
        root.previewSuppressed = false;
    }

    // Menu rows for one app. `enabled` is evaluated here so the QML side only
    // has to render the list.
    function menuItems(keyOrName) {
        var app = root.appByKey(keyOrName);
        if (!app)
            return [];
        var running = root.isRunning(app);
        var canMinimize = root.hasVisibleOnActiveWs(app);
        var pinnedNow = root.isAppPinned(app);
        return [
            { key: "new",       label: "New Window",    enabled: true },
            pinnedNow
                ? { key: "unpin", label: "Unpin from Dock", enabled: true }
                : { key: "pin",   label: "Pin to Dock",     enabled: true },
            { key: "minimize",  label: "Minimize All",  enabled: canMinimize },
            { key: "quit",      label: "Quit App",      enabled: running }
        ];
    }

    function runMenuAction(key) {
        var target = root.menuKey !== "" ? root.menuKey : root.menuName;
        var app = root.appByKey(target);
        root.closeMenu();
        if (!app)
            return false;
        if (key === "new") {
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
            root.minimizeAll(app, root.activeWorkspaceId());
            return true;
        }
        if (key === "quit") {
            root.quitApp(app);
            return true;
        }
        return false;
    }

    // ---- window actions -----------------------------------------------------
    // Moves visible windows of `app` strictly on workspace `ws` to
    // special:minimized and bounces the icon. Operates on validated addresses
    // directly from allClients (matching ALL classes of `app`).
    function minimizeAll(app, onlyWs) {
        if (!app)
            return false;
        var ws = (onlyWs && onlyWs > 0) ? Number(onlyWs) : root.activeWorkspaceId();
        if (ws <= 0)
            return false;

        var addrs = [];
        var classes = [];
        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (!c || c.minimized || c.workspaceId !== ws)
                continue;
            if (!root._matches(c.class, app) || !root._isValidAddress(c.address))
                continue;
            addrs.push(c.address);
            if (c.class && classes.indexOf(String(c.class)) === -1)
                classes.push(String(c.class));
        }
        if (addrs.length === 0)
            return false;

        var key = root._appKey(app);
        root._pendingMinimizeUntil[key] = {
            until: Date.now() + 500,
            ws: ws,
            classes: classes
        };
        root.bounce(key);

        var lines = [];
        for (var j = 0; j < addrs.length; j++) {
            var a = addrs[j];
            root._recordWindowWs(a, ws);
            root._recordMinimizedAt(a);
            lines.push("hyprctl dispatch \"hl.dsp.window.move({window = \\\"address:" + a + "\\\", "
                + "workspace = \\\"special:minimized\\\", follow = false})\" >/dev/null");
        }
        root._enqueueHypr(["sh", "-c", lines.join("; ")]);
        root._optimisticMarkMinimized(addrs, ws);
        minRefreshTimer.restart();
        return true;
    }

    // Closes every window of the app across all workspaces using validated
    // addresses, then safely cleans up a leftover tray/daemon process if the
    // binary basename is safe.
    function quitApp(app) {
        if (!app)
            return false;
        root.bounce(root._appKey(app));

        var addrs = [];
        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (!c || !root._matches(c.class, app) || !root._isValidAddress(c.address))
                continue;
            addrs.push(c.address);
        }
        if (addrs.length > 0) {
            var lines = [];
            for (var j = 0; j < addrs.length; j++) {
                lines.push("hyprctl dispatch \"hl.dsp.window.close({window = \\\"address:"
                    + addrs[j] + "\\\"})\" >/dev/null");
            }
            root._mutationSeq = root._mutationSeq + 1;
            root._enqueueHypr(["sh", "-c", lines.join("; ")]);
        }

        // Process cleanup for apps that keep a tray/daemon instance alive after
        // their last window closes. Extract a safe basename and pass it as a
        // positional argument (never interpolated into the shell script).
        var bin = "";
        if (!app.appId || app.appId === "") {
            var cmdToken = String(app.cmd || "").trim().split(/\s+/)[0] || "";
            var slash = cmdToken.lastIndexOf("/");
            bin = slash >= 0 ? cmdToken.slice(slash + 1) : cmdToken;
        } else {
            var seg = root._lastDnsSegment(app.appId);
            if (seg !== "")
                bin = seg;
        }
        if (bin !== "" && root._isSafeBinName(bin)) {
            Quickshell.execDetached(["sh", "-c",
                "sleep 1.2; pkill -i -x -- \"$1\" 2>/dev/null || true",
                "_", bin]);
        }
        return true;
    }

    // ---- minimize bounce ----------------------------------------------------
    // Set to the app key/name for ~420ms; Dock.qml animates the icon scale.
    property string bounceKey: ""
    property string bounceName: ""
    property int bounceSeq: 0

    function bounce(keyOrName) {
        var app = root.appByKey(keyOrName);
        if (app) {
            root.bounceKey = root._appKey(app);
            root.bounceName = String(app.name || "");
        } else {
            root.bounceKey = String(keyOrName || "");
            root.bounceName = String(keyOrName || "");
        }
        root.bounceSeq = root.bounceSeq + 1;
        bounceTimer.restart();
    }

    // Used by the CMD+M keybind: map the Hyprland window class back onto a
    // pinned OR dynamic running app and bounce that icon.
    function bounceForClass(cls) {
        var c = String(cls || "");
        if (c === "")
            return false;
        var p = root.pinnedApps;
        for (var i = 0; i < p.length; i++) {
            if (root._matches(c, p[i])) {
                root.bounce(root._appKey(p[i]));
                return true;
            }
        }
        var u = root.unpinnedRunningApps;
        for (var j = 0; j < u.length; j++) {
            if (root._matches(c, u[j])) {
                root.bounce(root._appKey(u[j]));
                return true;
            }
        }
        return false;
    }

    Timer {
        id: bounceTimer
        interval: 420
        repeat: false
        onTriggered: {
            root.bounceKey = "";
            root.bounceName = "";
        }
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
            previewOtherWs: root.previewOtherWs,
            anchorCenter: root.anchorCenter,
            menu: root.menuName,
            menuX: root.menuX,
            menuY: root.menuY,
            bounce: root.bounceName,
            bounceSeq: root.bounceSeq
        });
    }
}
