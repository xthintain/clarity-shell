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
        { name: "Files",    cmd: "clarity-files", icon: "io.clarity.Files",
          match: ["io.clarity.files", "clarity-files", "thunar", "org.xfce.thunar"] },
        { name: "Terminal", cmd: "clarity-term", icon: "io.clarity.Terminal",
          match: ["io.clarity.terminal", "clarity-term", "kitty", "foot", "alacritty", "com.mitchellh.ghostty"] },
        { name: "Monitor",  cmd: "clarity-monitor", icon: "io.clarity.Monitor",
          match: ["io.clarity.monitor", "clarity-monitor"] }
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

    property bool _pinsMigrated: false

    function _defaultPinnedByName(name) {
        for (var i = 0; i < root.defaultPinnedApps.length; i++) {
            if (root.defaultPinnedApps[i].name === name)
                return root.defaultPinnedApps[i];
        }
        return null;
    }

    function _buildMatchList(rawMatch, appId, cmd) {
        var out = [];
        var seen = {};
        function addTok(tok) {
            var s = String(tok || "").trim();
            if (s === "")
                return;
            var low = s.toLowerCase();
            if (seen[low])
                return;
            seen[low] = true;
            out.push(s);
        }
        if (rawMatch && rawMatch.length) {
            for (var i = 0; i < rawMatch.length; i++)
                addTok(rawMatch[i]);
        }
        var idStr = String(appId || "").trim();
        addTok(idStr);
        if (idStr.toLowerCase().indexOf("clarity-app-") === 0)
            addTok(idStr.slice(12));
        if (idStr !== "") {
            var entry = root._desktopEntryFor(idStr);
            if (entry) {
                addTok(entry.startupClass);
                addTok(entry.id);
            }
        }
        var cmdFirst = String(cmd || "").trim().split(/\s+/)[0] || "";
        if (cmdFirst !== "") {
            var slash = cmdFirst.lastIndexOf("/");
            var base = slash >= 0 ? cmdFirst.slice(slash + 1) : cmdFirst;
            var bLow = base.toLowerCase();
            if (base !== "" && bLow !== "sh" && bLow !== "bash" && bLow !== "env" && bLow !== "python" && bLow !== "python3")
                addTok(base);
        }
        return out;
    }

    function _pinnedEntryFromStored(e) {
        if (!e || typeof e !== "object")
            return null;
        var appId = String(e.appId || "");
        var name = String(e.name || appId);
        if (name === "" && appId === "")
            return null;
        var cmd = String(e.cmd || appId);
        // Migrate legacy built-in pins saved before Clarity Files/Terminal
        // replaced thunar/kitty, while preserving user-pinned apps untouched.
        if (appId === "") {
            var migratedDef = null;
            if (name === "Files" && cmd === "thunar")
                migratedDef = root._defaultPinnedByName("Files");
            else if (name === "Terminal" && cmd === "kitty")
                migratedDef = root._defaultPinnedByName("Terminal");
            if (migratedDef) {
                root._pinsMigrated = true;
                return {
                    name: migratedDef.name,
                    cmd: migratedDef.cmd,
                    icon: migratedDef.icon,
                    iconSource: root._resolvePinnedIconSource(migratedDef.icon, "", ""),
                    match: migratedDef.match.slice(),
                    appId: "",
                    pinned: true
                };
            }
        }
        var iconName = String(e.icon || "");
        if (iconName === "" && appId !== "")
            iconName = root.resolveIconNameForAppId(appId);
        if (iconName === "")
            iconName = appId || name;
        var origMatch = (e.match && e.match.length) ? e.match : [appId || name];
        var matchList = appId !== "" ? root._buildMatchList(origMatch, appId, cmd) : origMatch;
        if (matchList.length > origMatch.length)
            root._pinsMigrated = true;
        return {
            name: name,
            cmd: cmd,
            icon: iconName,
            iconSource: root._resolvePinnedIconSource(iconName, appId, e.iconSource),
            match: matchList,
            appId: appId,
            pinned: true
        };
    }

    function _buildPinned() {
        root._pinsMigrated = false;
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
        if (root._pinsMigrated) {
            root._pinsMigrated = false;
            root._persistPinned();
        }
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
        var cmd = String(app.cmd || appId);
        var iconName = root.resolveIconNameForAppId(appId);
        if (iconName === "")
            iconName = String(app.icon || appId);
        var matchList = root._buildMatchList(app.match, appId, cmd);
        root.pinnedApps = root.pinnedApps.concat([{
            name: String(app.name || appId),
            cmd: cmd,
            icon: iconName,
            iconSource: String(app.iconSource || root.resolveIconForAppId(appId)),
            match: matchList.length > 0 ? matchList : [appId],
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
        var home = String(Quickshell.env("HOME") || "");
        var curPath = String(Quickshell.env("PATH") || "/usr/local/bin:/usr/bin:/bin");
        var localBin = home !== "" ? (home + "/.local/bin") : "";
        if (localBin !== "" && parts[0].indexOf("/") === -1
                && (":" + curPath + ":").indexOf(":" + localBin + ":") === -1) {
            Quickshell.execDetached(["env", "PATH=" + localBin + ":" + curPath].concat(parts));
        } else {
            Quickshell.execDetached(parts);
        }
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

    // Native clarity-wm window tracking (CWindow::setHidden in place on the
    // window's real workspace — no special:minimized workspace needed).
    // Falls back gracefully to `hyprctl clients -j` if clarity-wm.so is not loaded.
    property var minimizedClients: []
    property var allClients: []
    property string _allClientsJson: ""
    property string _minimizedJson: ""
    property bool _clientsLoaded: false
    property bool _clarityWmAvailable: false
    property var _minimizedAddrs: ({})
    property bool _minRefreshQueued: false

    function activeWorkspaceId() {
        return (Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.id > 0)
            ? Number(Hyprland.focusedWorkspace.id) : 0;
    }

    function _normalizedAddress(a) {
        var s = String(a || "");
        return s.indexOf("0x") === 0 ? s.slice(2) : s;
    }

    function _applyClarityWindows(code, text) {
        if (code !== 0) {
            root._clarityWmAvailable = false;
            fallbackPoll.running = true;
            return;
        }
        if (root._pollStartSeq !== root._mutationSeq
                || hyprQueueProc.running || root._hyprQueue.length > 0) {
            minRefreshTimer.restart();
            return;
        }
        var raw = String(text || "").trim();
        if (raw.indexOf("[") !== 0) {
            root._clarityWmAvailable = false;
            fallbackPoll.running = true;
            return;
        }
        var all;
        try { all = JSON.parse(raw); } catch (e) {
            root._clarityWmAvailable = false;
            fallbackPoll.running = true;
            return;
        }
        if (!all || all.length === undefined) {
            root._clarityWmAvailable = false;
            fallbackPoll.running = true;
            return;
        }
        root._clarityWmAvailable = true;
        var out = [];
        var allList = [];
        var addrs = {};
        for (var i = 0; i < all.length; i++) {
            var c = all[i];
            if (!c || !root._isValidAddress(c.address))
                continue;
            var wsId = Number(c.workspaceId || 0);
            var isMin = Boolean(c.minimized);
            allList.push({
                address: c.address,
                class: String(c.class || ""),
                title: String(c.title || ""),
                workspaceId: wsId,
                workspaceName: String(c.workspaceName || ""),
                x: Number(c.x || 0),
                y: Number(c.y || 0),
                width: Number(c.width || 0),
                height: Number(c.height || 0),
                minimized: isMin,
                maximized: Boolean(c.maximized),
                active: Boolean(c.active),
                origWs: wsId,
                minimizedSeq: Number(c.minimizedSeq || 0)
            });
            if (!isMin)
                continue;
            out.push({
                address: c.address,
                class: String(c.class || ""),
                title: String(c.title || ""),
                origWs: wsId,
                minimizedSeq: Number(c.minimizedSeq || 0)
            });
            var a = root._normalizedAddress(c.address);
            if (a !== "")
                addrs[a] = true;
        }
        root._clientsLoaded = true;
        var allJson = JSON.stringify(allList);
        if (allJson !== root._allClientsJson) {
            root._allClientsJson = allJson;
            root.allClients = allList;
        }
        var s = JSON.stringify(out);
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

    function _applyFallbackClients(code, text) {
        if (code !== 0)
            return;
        if (root._pollStartSeq !== root._mutationSeq
                || hyprQueueProc.running || root._hyprQueue.length > 0) {
            minRefreshTimer.restart();
            return;
        }
        var all;
        try { all = JSON.parse(String(text || "")); } catch (e) { return; }
        if (!all || all.length === undefined)
            return;
        var allList = [];
        for (var i = 0; i < all.length; i++) {
            var c = all[i];
            if (!c || !root._isValidAddress(c.address))
                continue;
            var wsName = (c.workspace && c.workspace.name) ? String(c.workspace.name) : "";
            var wsId = (c.workspace && c.workspace.id) ? Number(c.workspace.id) : 0;
            if (wsName.indexOf("special:") === 0)
                continue;
            var atArr = (c.at && c.at.length >= 2) ? c.at : [0, 0];
            var szArr = (c.size && c.size.length >= 2) ? c.size : [0, 0];
            allList.push({
                address: c.address,
                class: String(c.class || ""),
                title: String(c.title || ""),
                workspaceId: wsId,
                workspaceName: wsName,
                x: Number(atArr[0] || 0),
                y: Number(atArr[1] || 0),
                width: Number(szArr[0] || 0),
                height: Number(szArr[1] || 0),
                minimized: false,
                maximized: false,
                active: false,
                origWs: wsId,
                minimizedSeq: 0
            });
        }
        root._clientsLoaded = true;
        var allJson = JSON.stringify(allList);
        if (allJson !== root._allClientsJson) {
            root._allClientsJson = allJson;
            root.allClients = allList;
        }
        if (root._minimizedJson !== "[]") {
            root._minimizedJson = "[]";
            root.minimizedClients = [];
        }
        root._minimizedAddrs = ({});
        if (root._minRefreshQueued) {
            root._minRefreshQueued = false;
            root.refreshMinimized();
        }
    }

    // Primary poll: native `hyprctl clarity windows` from clarity-wm.so.
    Process {
        id: minPoll
        command: ["hyprctl", "clarity", "windows"]
        stdout: StdioCollector { id: minOut }
        onExited: function (code) { root._applyClarityWindows(code, minOut.text); }
    }

    // Fallback poll when clarity-wm.so is not loaded in the current session.
    Process {
        id: fallbackPoll
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector { id: fallbackOut }
        onExited: function (code) { root._applyFallbackClients(code, fallbackOut.text); }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            var name = String(event.name || "");
            if (name === "claritywm"
                    || name === "openwindow"
                    || name === "closewindow"
                    || name === "destroywindow"
                    || name === "movewindow"
                    || name === "movewindowv2") {
                minRefreshTimer.restart();
            } else if (name === "activewindow"
                    || name === "activewindowv2"
                    || name === "windowtitlev2") {
                // Defer non-structural focus/title refreshes until after the
                // workspace slide animation settles so we don't spawn hyprctl
                // mid-frame.
                settledRefreshTimer.restart();
            }
        }
        function onFocusedWorkspaceChanged() {
            root.clearPeek();
            root.syncPreview();
            settledRefreshTimer.restart();
        }
    }

    Timer {
        id: minRefreshTimer
        interval: 35
        repeat: false
        onTriggered: root.refreshMinimized()
    }

    Timer {
        id: settledRefreshTimer
        interval: 260
        repeat: false
        onTriggered: root.refreshMinimized()
    }

    // Safety net poll in case a compositor event is missed (all structural
    // window events already trigger minRefreshTimer / settledRefreshTimer).
    Timer {
        interval: 30000
        running: !LockState.locked
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshMinimized()
    }

    function refreshMinimized() {
        if (minPoll.running || fallbackPoll.running) {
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
        if (root._clarityWmAvailable && wsId > 0) {
            for (var j = 0; j < root.allClients.length; j++) {
                var c = root.allClients[j];
                if (c && c.active && !c.minimized && c.workspaceId === wsId && root._matches(c.class, app))
                    return true;
            }
        }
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
    //   4. trailing `-app` suffix stripped (Electron desktopName mismatch)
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

        // Pass 4: strip trailing "-app" suffix (e.g. Electron desktopName
        // "foo-app.desktop" while system entry remains "foo.desktop").
        if (seg.length > 4 && seg.slice(-4) === "-app") {
            var baseSeg = seg.slice(0, -4);
            for (var p4 = 0; p4 < vals.length; p4++) {
                var e4 = vals[p4];
                if (!e4)
                    continue;
                var eid4 = root._stripDesktop(e4.id);
                var eSeg4 = root._lastDnsSegment(eid4);
                var sc4 = root._stripDesktop(e4.startupClass);
                var scSeg4 = root._lastDnsSegment(sc4);
                var nm4 = String(e4.name || "").trim().toLowerCase();
                if (eSeg4 === baseSeg || (scSeg4 !== "" && scSeg4 === baseSeg) || nm4 === baseSeg)
                    return e4;
            }
        }
        return null;
    }

    // Cached O(1) lookups for running appId -> iconName / iconSource; cleared
    // whenever DesktopEntries updates in refreshIcons().
    property var _iconNameCache: ({})
    property var _iconSourceCache: ({})

    function resolveIconNameForAppId(appId) {
        var raw = String(appId || "").trim();
        if (raw === "")
            return "";
        var key = raw.toLowerCase();
        if (root._iconNameCache[key] !== undefined)
            return root._iconNameCache[key];
        var entry = root._desktopEntryFor(raw);
        var res = (entry && entry.icon && String(entry.icon).trim() !== "")
            ? String(entry.icon).trim()
            : raw;
        root._iconNameCache[key] = res;
        return res;
    }

    // Resolve a running appId to a real icon URL via Quickshell icon theme or
    // multi-pass DesktopEntries lookup (no arbitrary substring hijacking).
    function resolveIconForAppId(appId) {
        var raw = String(appId || "").trim();
        if (raw === "")
            return "";
        var low = raw.toLowerCase();
        if (root._iconSourceCache[low] !== undefined)
            return root._iconSourceCache[low];
        var res = "";
        var direct = Quickshell.iconPath(raw, true);
        if (direct !== "") {
            res = direct;
        } else {
            var directLow = Quickshell.iconPath(low, true);
            if (directLow !== "") {
                res = directLow;
            } else {
                var entry = root._desktopEntryFor(raw);
                if (entry && entry.icon) {
                    var ep = Quickshell.iconPath(String(entry.icon), true);
                    if (ep !== "")
                        res = ep;
                }
                if (res === "") {
                    var seg = root._lastDnsSegment(raw);
                    if (seg !== "" && seg !== low) {
                        var segPath = Quickshell.iconPath(seg, true);
                        if (segPath !== "")
                            res = segPath;
                    }
                }
            }
        }
        root._iconSourceCache[low] = res;
        return res;
    }

    function refreshIcons() {
        root._iconNameCache = ({});
        root._iconSourceCache = ({});
        var pinnedChanged = false;
        var matchEnriched = false;
        var nextPinned = [];
        for (var i = 0; i < root.pinnedApps.length; i++) {
            var p = root.pinnedApps[i];
            var curSrc = String(p.iconSource || "");
            var newSrc = curSrc;
            var newIcon = p.icon;
            if (curSrc === "" && p.appId) {
                var resolved = root._resolvePinnedIconSource(p.icon, p.appId, "");
                if (resolved !== "") {
                    newSrc = resolved;
                    newIcon = root.resolveIconNameForAppId(p.appId) || p.icon;
                    pinnedChanged = true;
                }
            }
            var curMatch = (p.match && p.match.length) ? p.match : [p.appId || p.name];
            var newMatch = p.appId ? root._buildMatchList(curMatch, p.appId, p.cmd) : curMatch;
            if (newMatch.length > curMatch.length) {
                pinnedChanged = true;
                matchEnriched = true;
            }
            if (pinnedChanged && (newSrc !== curSrc || newMatch.length > curMatch.length)) {
                nextPinned.push({
                    name: p.name,
                    cmd: p.cmd,
                    icon: newIcon,
                    iconSource: newSrc,
                    match: newMatch,
                    appId: p.appId,
                    pinned: true
                });
            } else {
                nextPinned.push(p);
            }
        }
        if (pinnedChanged) {
            root.pinnedApps = nextPinned;
            if (matchEnriched)
                root._persistPinned();
        }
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
    // Scoped to the single icon that was just clicked so moving to another
    // icon (or leaving and re-entering) never stays stuck suppressed.
    property string previewSuppressedKey: ""
    property bool previewCardHovered: false
    property var previewWindows: []
    property var previewWindowClients: []
    // Minimized clients of `previewApp` on the active workspace so hovering a
    // minimized app still reveals a restore card.
    property var previewMinimized: []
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

    // Single authoritative dwell timer so icon-to-icon glides and rapid
    // leave/re-enter never race across multiple Repeater delegates.
    property string _pendingHoverKey: ""
    property real _pendingHoverCenter: 0
    property var _pendingHoverScreen: null

    Timer {
        id: hoverDwellTimer
        interval: 240
        repeat: false
        onTriggered: {
            var key = root._pendingHoverKey;
            if (key === "" || root.hoveredKey !== key)
                return;
            if (root.previewSuppressedKey === key || root.menuKey !== "")
                return;
            if (root._pendingHoverScreen)
                root.dockScreen = root._pendingHoverScreen;
            root.requestPreview(key, root._pendingHoverCenter);
        }
    }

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

    function suppressPreview(keyOrApp) {
        var k = "";
        if (typeof keyOrApp === "string")
            k = keyOrApp;
        else if (keyOrApp)
            k = root._appKey(keyOrApp);
        if (k === "")
            k = root.hoveredKey;
        root.previewSuppressedKey = k;
        hoverDwellTimer.stop();
        root._pendingHoverKey = "";
        root.clearPreview();
    }

    function clearSuppressed(key) {
        if (root.menuKey !== "")
            return;
        if (!key || key === "" || root.previewSuppressedKey === key)
            root.previewSuppressedKey = "";
    }

    function onSlotHovered(app, hovered, screenObj, centerX, isRunningNow) {
        var k = root._appKey(app);
        root.setHovered(app, hovered);
        if (hovered) {
            // Moving onto a different icon immediately lifts click-suppression
            // that belonged to the previously clicked icon.
            if (root.previewSuppressedKey !== "" && root.previewSuppressedKey !== k)
                root.previewSuppressedKey = "";
            root.cancelClearPreview();
            if (!isRunningNow || root.previewSuppressedKey === k || root.menuKey !== "") {
                hoverDwellTimer.stop();
                root._pendingHoverKey = "";
                if (!isRunningNow && root.previewKey !== "")
                    root.scheduleClearPreview();
                return;
            }
            if (root.previewKey === k) {
                // Re-entering the icon whose preview is still open: keep it
                // open seamlessly and refresh its anchor without flicker.
                hoverDwellTimer.stop();
                root._pendingHoverKey = "";
                if (screenObj)
                    root.dockScreen = screenObj;
                root.anchorCenter = centerX;
                root.syncPreview();
                return;
            }
            root._pendingHoverKey = k;
            root._pendingHoverCenter = centerX;
            root._pendingHoverScreen = screenObj;
            // Fast 45ms switch when gliding from an open preview onto another
            // running icon; crisp 240ms dwell when opening from rest.
            hoverDwellTimer.interval = root.previewKey !== "" ? 45 : 240;
            hoverDwellTimer.restart();
        } else {
            if (root._pendingHoverKey === k) {
                hoverDwellTimer.stop();
                root._pendingHoverKey = "";
            }
            if (root.menuKey === "" && root.previewSuppressedKey === k)
                root.previewSuppressedKey = "";
            if (root.previewKey === k)
                root.scheduleClearPreview();
        }
    }

    function _computePreviewData(app) {
        var curWs = root.activeWorkspaceId();
        var curClients = [];
        var otherWs = 0;
        var otherCount = 0;
        var firstVisibleWs = 0;
        var firstMinWs = 0;

        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (!c || !root._matches(c.class, app))
                continue;
            var cWs = c.minimized ? (c.origWs > 0 ? c.origWs : c.workspaceId) : c.workspaceId;
            if (curWs <= 0 || cWs <= 0 || cWs === curWs) {
                curClients.push(c);
            } else {
                otherCount += 1;
                if (!c.minimized && firstVisibleWs === 0)
                    firstVisibleWs = cWs;
                else if (c.minimized && firstMinWs === 0)
                    firstMinWs = cWs;
            }
        }

        // Pair all active-workspace clients (both normal and minimized) against
        // live Wayland toplevels in a single pass so minimized windows also get
        // their exact ScreencopyView toplevel without colliding with normal ones.
        var appToplevels = root.windowsFor(app);
        var pairs = root.toplevelsForClients(curClients, appToplevels);
        var topByAddr = {};
        var activeWins = [];
        var activeClients = [];
        for (var p = 0; p < pairs.length; p++) {
            var pair = pairs[p];
            if (!pair || !pair.client || !pair.toplevel)
                continue;
            if (pair.client.address)
                topByAddr[pair.client.address] = pair.toplevel;
            if (!pair.client.minimized) {
                activeWins.push(pair.toplevel);
                activeClients.push(pair.client);
            }
        }

        if (activeWins.length === 0 && (curWs <= 0 || !root._clientsLoaded)) {
            activeWins = appToplevels;
            activeClients = [];
        }

        var curMin = [];
        for (var m = 0; m < curClients.length; m++) {
            var mc = curClients[m];
            if (!mc || !mc.minimized)
                continue;
            curMin.push({
                address: mc.address,
                class: mc.class,
                title: mc.title,
                workspaceId: mc.workspaceId,
                workspaceName: mc.workspaceName,
                x: Number(mc.x || 0),
                y: Number(mc.y || 0),
                width: Number(mc.width || 0),
                height: Number(mc.height || 0),
                minimized: true,
                origWs: mc.origWs,
                minimizedSeq: Number(mc.minimizedSeq || 0),
                toplevel: (mc.address && topByAddr[mc.address]) ? topByAddr[mc.address] : null
            });
        }

        if (activeWins.length > 0 || curMin.length > 0)
            return { wins: activeWins, winClients: activeClients, minimized: curMin, otherWs: 0, otherCount: 0 };

        otherWs = firstVisibleWs > 0 ? firstVisibleWs : firstMinWs;
        return { wins: [], winClients: [], minimized: [], otherWs: otherWs, otherCount: otherCount };
    }

    function requestPreview(keyOrName, center) {
        // The context menu owns the area above the dock: no hover thumbnail
        // may appear while it is open.
        var app = root.appByKey(keyOrName);
        var k = app ? root._appKey(app) : String(keyOrName || "");
        if ((k !== "" && root.previewSuppressedKey === k) || root.menuKey !== "")
            return false;
        if (!app) {
            root.clearPreview();
            return false;
        }
        var data = root._computePreviewData(app);
        if (data.wins.length === 0 && data.minimized.length === 0 && data.otherWs <= 0) {
            root.clearPreview();
            return false;
        }
        root.cancelClearPreview();
        root.previewKey = root._appKey(app);
        root.previewName = String(app.name || "");
        root.previewApp = app;
        root.previewWindows = data.wins;
        root.previewWindowClients = data.winClients;
        root.previewMinimized = data.minimized;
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
        if (data.wins.length === 0 && data.minimized.length === 0 && data.otherWs <= 0) {
            root.clearPreview();
            return;
        }
        root.previewApp = app;
        root.previewWindows = data.wins;
        root.previewWindowClients = data.winClients;
        root.previewMinimized = data.minimized;
        root.previewOtherWs = data.otherWs;
        root.previewOtherCount = data.otherCount;
    }

    Timer {
        id: previewHideTimer
        interval: 220
        repeat: false
        onTriggered: {
            if (root.previewCardHovered || root.previewCursorKeep)
                return;
            if (root.hoveredKey !== "" && root.hoveredKey === root.previewKey)
                return;
            root.clearPreview();
        }
    }

    function scheduleClearPreview() {
        if (!previewHideTimer.running)
            previewHideTimer.start();
    }

    function cancelClearPreview() {
        previewHideTimer.stop();
    }

    // ---- Aero Peek (full source-size preview on DockPreview hover) ----------
    property var peekToplevel: null
    property real peekX: 0
    property real peekY: 0
    property real peekW: 0
    property real peekH: 0
    property string peekTitle: ""

    Timer {
        id: peekHideTimer
        interval: 45
        repeat: false
        onTriggered: root.clearPeek()
    }

    function startPeek(toplevel, clientHint) {
        if (!toplevel)
            return;
        peekHideTimer.stop();
        var matched = (clientHint && clientHint.width > 40 && clientHint.height > 40) ? clientHint : null;
        if (!matched) {
            var curWs = root.activeWorkspaceId();
            var wsVisibleClients = [];
            var wsAllClients = [];
            var anyClients = [];
            for (var i = 0; i < root.allClients.length; i++) {
                var c = root.allClients[i];
                if (!c)
                    continue;
                anyClients.push(c);
                var cWs = c.minimized ? (c.origWs > 0 ? c.origWs : c.workspaceId) : c.workspaceId;
                if (curWs <= 0 || cWs === curWs) {
                    wsAllClients.push(c);
                    if (!c.minimized)
                        wsVisibleClients.push(c);
                }
            }
            var pairs = root.toplevelsForClients(wsVisibleClients, [toplevel]);
            if (pairs.length === 0)
                pairs = root.toplevelsForClients(wsAllClients, [toplevel]);
            if (pairs.length === 0)
                pairs = root.toplevelsForClients(anyClients, [toplevel]);
            matched = (pairs.length > 0 && pairs[0].client) ? pairs[0].client : null;
        }
        if (matched && matched.width > 40 && matched.height > 40) {
            root.peekX = Number(matched.x || 0);
            root.peekY = Number(matched.y || 0);
            root.peekW = Number(matched.width || 0);
            root.peekH = Number(matched.height || 0);
        } else {
            root.peekX = 0;
            root.peekY = 0;
            root.peekW = 0;
            root.peekH = 0;
        }
        root.peekTitle = (matched && matched.title) ? String(matched.title) : root.label(toplevel);
        root.peekToplevel = toplevel;
    }

    function startPeekOtherWorkspace(app) {
        if (!app || root.previewOtherWs <= 0)
            return false;
        var wins = root.windowsForWorkspace(app, root.previewOtherWs);
        if (wins.length === 0)
            return false;
        root.startPeek(wins[0]);
        return true;
    }

    function scheduleClearPeek(toplevel) {
        if (toplevel && root.peekToplevel && root.peekToplevel !== toplevel)
            return;
        peekHideTimer.restart();
    }

    function clearPeek() {
        peekHideTimer.stop();
        root.peekToplevel = null;
        root.peekX = 0;
        root.peekY = 0;
        root.peekW = 0;
        root.peekH = 0;
        root.peekTitle = "";
    }

    function clearPreview() {
        previewHideTimer.stop();
        root.clearPeek();
        root.previewCursorKeep = false;
        root.previewCardHovered = false;
        root.previewKey = "";
        root.previewName = "";
        root.previewApp = null;
        root.previewWindows = [];
        root.previewWindowClients = [];
        root.previewMinimized = [];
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
                var orig = c.workspaceId > 0 ? c.workspaceId : ws;
                nextAll.push({
                    address: c.address,
                    class: c.class,
                    title: c.title,
                    workspaceId: orig,
                    workspaceName: c.workspaceName || String(orig),
                    x: Number(c.x || 0),
                    y: Number(c.y || 0),
                    width: Number(c.width || 0),
                    height: Number(c.height || 0),
                    minimized: true,
                    maximized: Boolean(c.maximized),
                    active: false,
                    origWs: orig,
                    minimizedSeq: Number(c.minimizedSeq || 0)
                });
                newlyMin.push({
                    address: c.address,
                    class: c.class,
                    title: c.title,
                    origWs: orig,
                    minimizedSeq: Number(c.minimizedSeq || 0)
                });
            } else {
                nextAll.push(c);
            }
        }
        root._allClientsJson = JSON.stringify(nextAll);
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
        for (var i = 0; i < addrs.length; i++)
            addrSet[addrs[i]] = true;

        var lastAddr = addrs.length > 0 ? addrs[addrs.length - 1] : "";
        var nextAll = [];
        for (var j = 0; j < root.allClients.length; j++) {
            var c = root.allClients[j];
            if (c && addrSet[c.address]) {
                var orig = c.workspaceId > 0 ? c.workspaceId : ws;
                nextAll.push({
                    address: c.address,
                    class: c.class,
                    title: c.title,
                    workspaceId: orig,
                    workspaceName: c.workspaceName || String(orig),
                    x: Number(c.x || 0),
                    y: Number(c.y || 0),
                    width: Number(c.width || 0),
                    height: Number(c.height || 0),
                    minimized: false,
                    maximized: Boolean(c.maximized),
                    active: c.address === lastAddr,
                    origWs: orig,
                    minimizedSeq: 0
                });
            } else if (c) {
                nextAll.push({
                    address: c.address,
                    class: c.class,
                    title: c.title,
                    workspaceId: c.workspaceId,
                    workspaceName: c.workspaceName,
                    x: Number(c.x || 0),
                    y: Number(c.y || 0),
                    width: Number(c.width || 0),
                    height: Number(c.height || 0),
                    minimized: c.minimized,
                    maximized: Boolean(c.maximized),
                    active: false,
                    origWs: c.origWs,
                    minimizedSeq: Number(c.minimizedSeq || 0)
                });
            }
        }
        root._allClientsJson = JSON.stringify(nextAll);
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

    function _optimisticMarkClosed(addrs) {
        root._mutationSeq = root._mutationSeq + 1;
        var addrSet = {};
        for (var i = 0; i < addrs.length; i++)
            addrSet[addrs[i]] = true;

        var nextAll = [];
        for (var j = 0; j < root.allClients.length; j++) {
            var c = root.allClients[j];
            if (c && !addrSet[c.address])
                nextAll.push(c);
        }
        root._allClientsJson = JSON.stringify(nextAll);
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

    // Restore one minimized window in place via clarity-wm.
    property string lastRestoreCmd: ""

    function restoreMinimized(addr) {
        if (!root._isValidAddress(addr))
            return false;
        var targetWs = 0;
        for (var i = 0; i < root.allClients.length; i++) {
            if (root.allClients[i] && root.allClients[i].address === addr) {
                targetWs = Number(root.allClients[i].workspaceId || 0);
                break;
            }
        }
        if (targetWs <= 0)
            targetWs = root.activeWorkspaceId();
        var argv = ["hyprctl", "clarity", "unminimize", addr];
        root.lastRestoreCmd = argv.join(" ");
        root._enqueueHypr(argv);
        root._optimisticMarkRestored([addr], targetWs);
        minRefreshTimer.restart();
        return true;
    }

    // Restore ONLY the most recently minimized window belonging to the active
    // workspace (CMD+Shift+M / IPC dock.restoreLastOnActiveWs).
    function restoreLastOnActiveWs() {
        var curWs = root.activeWorkspaceId();
        if (curWs <= 0)
            return false;
        var best = null;
        var bestSeq = -1;
        for (var i = 0; i < root.minimizedClients.length; i++) {
            var m = root.minimizedClients[i];
            if (!m || !root._isValidAddress(m.address) || m.origWs !== curWs)
                continue;
            var seq = Number(m.minimizedSeq || 0);
            if (best === null || seq >= bestSeq) {
                best = m;
                bestSeq = seq;
            }
        }
        var argv = ["hyprctl", "clarity", "restore-last", String(curWs)];
        root.lastRestoreCmd = argv.join(" ");
        root._enqueueHypr(argv);
        if (best) {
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
            root._optimisticMarkRestored([best.address], curWs);
        }
        minRefreshTimer.restart();
        return best !== null;
    }

    // Track recent minimizeAll() calls by app key + workspace so rapid
    // click-to-toggle on the same workspace still restores immediately.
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

    // Restore minimized windows of `app` in place on `targetWs` via clarity-wm.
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
            if (m.origWs !== ws)
                continue;
            addrs.push(m.address);
        }
        if (addrs.length === 0)
            return false;

        var argv = ["hyprctl", "clarity", "unminimize-ws", String(ws), addrs.join(",")];
        root.lastRestoreCmd = argv.join(" ");
        root._enqueueHypr(argv);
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

    // Focus and raise a specific window on the current workspace via clarity-wm.
    function focusAddress(addr) {
        if (!root._isValidAddress(addr))
            return false;
        if (root._clarityWmAvailable) {
            root._enqueueHypr(["hyprctl", "clarity", "focus", addr]);
            return true;
        }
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

        // Cross-workspace click: switch workspace directly over Hyprland's
        // native UNIX IPC socket (zero fork/exec latency), never mix layers or
        // trigger minimize/restore UI during the switch.
        if (onCurVisible.length === 0 && onCurMin.length === 0
                && !root._wasJustMinimized(app, curWs)
                && (otherVisible.length > 0 || otherMin.length > 0)) {
            var targetWs = otherVisible.length > 0 ? Number(otherVisible[0].workspaceId) : Number(otherMin[0].origWs);
            if (isNaN(targetWs) || targetWs <= 0)
                return false;
            Hyprland.dispatch("hl.dsp.focus({workspace = \"" + targetWs + "\"})");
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
        var k = root._appKey(app);
        root.clearPreview();
        hoverDwellTimer.stop();
        root._pendingHoverKey = "";
        root.previewSuppressedKey = k;
        // Coordinates first: menuName/menuKey make the popup "ready", and it
        // latches its position at that moment.
        root.menuX = x;
        root.menuY = y;
        root.menuKey = k;
        root.menuName = String(app.name || "");
        return true;
    }

    function closeMenu() {
        root.menuKey = "";
        root.menuName = "";
        root.previewSuppressedKey = "";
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
    // Hides visible windows of `app` in place on workspace `ws` via clarity-wm
    // (CWindow::setHidden — never uses special:minimized) and bounces the icon.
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

        root._enqueueHypr(["hyprctl", "clarity", "minimize-ws", String(ws), addrs.join(",")]);
        root._optimisticMarkMinimized(addrs, ws);
        minRefreshTimer.restart();
        return true;
    }

    // Close a single window directly (works for both active and minimized windows
    // without restoring/focusing it first). Falls back to Wayland toplevel.close()
    // if no compositor address is available yet.
    function closeWindow(addr, toplevel) {
        var resolved = String(addr || "").trim();
        if (!root._isValidAddress(resolved) && toplevel) {
            var pairs = root.toplevelsForClients(root.allClients, [toplevel]);
            if (pairs.length > 0 && pairs[0].client && root._isValidAddress(pairs[0].client.address))
                resolved = pairs[0].client.address;
        }
        root.clearPeek();
        if (root._isValidAddress(resolved)) {
            if (root._clarityWmAvailable) {
                root._enqueueHypr(["hyprctl", "clarity", "close", resolved]);
            } else {
                root._enqueueHypr(["hyprctl", "dispatch",
                    "hl.dsp.window.close({window = \"address:" + resolved + "\"})"]);
            }
            root._optimisticMarkClosed([resolved]);
            minRefreshTimer.restart();
            settledRefreshTimer.restart();
            return true;
        }
        if (toplevel && typeof toplevel.close === "function") {
            try {
                toplevel.close();
                minRefreshTimer.restart();
                settledRefreshTimer.restart();
                return true;
            } catch (e) {
            }
        }
        return false;
    }

    // Close all windows of `app` residing on workspace `wsId` (used by the
    // other-workspace preview card's close button).
    function closeAppOnWorkspace(app, wsId) {
        if (!app || !wsId || wsId <= 0)
            return false;
        var addrs = [];
        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (!c || !root._matches(c.class, app) || !root._isValidAddress(c.address))
                continue;
            var cWs = c.minimized ? (c.origWs > 0 ? c.origWs : c.workspaceId) : c.workspaceId;
            if (cWs === wsId)
                addrs.push(c.address);
        }
        if (addrs.length === 0)
            return false;
        root.clearPeek();
        if (root._clarityWmAvailable) {
            root._enqueueHypr(["hyprctl", "clarity", "close", addrs.join(",")]);
        } else {
            var lines = [];
            for (var j = 0; j < addrs.length; j++) {
                lines.push("hyprctl dispatch \"hl.dsp.window.close({window = \\\"address:"
                    + addrs[j] + "\\\"})\" >/dev/null");
            }
            root._enqueueHypr(["sh", "-c", lines.join("; ")]);
        }
        root._optimisticMarkClosed(addrs);
        minRefreshTimer.restart();
        settledRefreshTimer.restart();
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
            if (root._clarityWmAvailable) {
                root._enqueueHypr(["hyprctl", "clarity", "close", addrs.join(",")]);
            } else {
                var lines = [];
                for (var j = 0; j < addrs.length; j++) {
                    lines.push("hyprctl dispatch \"hl.dsp.window.close({window = \\\"address:"
                        + addrs[j] + "\\\"})\" >/dev/null");
                }
                root._enqueueHypr(["sh", "-c", lines.join("; ")]);
            }
            root._optimisticMarkClosed(addrs);
            minRefreshTimer.restart();
            settledRefreshTimer.restart();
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
            previewMinimizedCount: root.previewMinimized.length,
            previewOtherWs: root.previewOtherWs,
            peekActive: root.peekToplevel !== null,
            peekTitle: root.peekTitle,
            peekRect: [root.peekX, root.peekY, root.peekW, root.peekH],
            anchorCenter: root.anchorCenter,
            menu: root.menuName,
            menuX: root.menuX,
            menuY: root.menuY,
            bounce: root.bounceName,
            bounceSeq: root.bounceSeq
        });
    }
}
