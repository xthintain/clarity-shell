// NotificationStore.qml — toast queue + persisted history (singleton).
// The NotificationServer instance lives in shell.qml (it has no default
// property, so children cannot be declared inside it); this singleton holds
// the queue and the history, mirroring the pattern already validated in P0.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Wayland

// Root is an Item, not a QtObject: the persistence Process below must be a
// declared child, and only Item (via its `data` default property) allows that.
Item {
    id: root

    // ---- tunables -----------------------------------------------------------
    // maxToasts is driven by the Settings panel (ShellState.toastCount).
    property int maxToasts: 4
    readonly property int historyLimit: 50

    readonly property int timeoutLow: 5000
    readonly property int timeoutNormal: 8000
    // Critical notifications never auto-expire.

    // ---- state --------------------------------------------------------------
    // Each toast entry: { id: <int>, ntf: <Notification>, count: <int>, stamp: <ms> }
    // NOTE: do not declare `signal toastsChanged()` — `property var toasts`
    // already generates it and redeclaring is an illegal override.
    property var toasts: []
    property var _closedBound: ({})

    // Live (non-destroyed) toasts only: guards against QML nulling out a
    // destroyed Notification QObject if a client closes it via D-Bus.
    readonly property var _liveToasts: {
        var out = [];
        for (var i = 0; i < root.toasts.length; i++) {
            var e = root.toasts[i];
            if (e && e.ntf)
                out.push(e);
        }
        return out;
    }

    // How many queued toasts are folded behind the "+N more" chip. Reactive so
    // changing maxToasts (Settings -> toastCount) updates it immediately.
    readonly property int overflowCount: Math.max(0, root._liveToasts.length - root.maxToasts)

    // The first `maxToasts` entries, i.e. what the stack actually draws.
    readonly property var visibleToasts: root._liveToasts.length > root.maxToasts
                                         ? root._liveToasts.slice(0, root.maxToasts)
                                         : root._liveToasts

    // Persisted history, newest first. Each entry:
    //   { key, id, appName, appIcon, summary, body, urgency, time, live }
    // `live` is the tracked Notification object while it still exists in this
    // process; entries restored from disk have live = null and can only be
    // removed locally (the server no longer knows about them).
    property var history: []

    // Notifications that arrived while the session was locked.
    property int unreadCount: 0

    // Held back while locked; replayed as toasts on unlock (the design tag
    // requires "unlock 后补显未读"). Tracked objects stay alive because
    // add() sets ntf.tracked = true before we queue them.
    property var lockedQueue: []

    // ---- persistence --------------------------------------------------------
    readonly property string storeDir: Quickshell.statePath("clarity")
    readonly property string storePath: Quickshell.statePath("clarity/notifications.json")

    property string _loadBuf: ""

    // Read once at startup with `cat` (no FileView adapter needed: the payload
    // is a plain JSON array of primitives).
    Process {
        id: loader
        command: ["cat", root.storePath]
        stdout: SplitParser {
            onRead: function (line) { root._loadBuf += line + "\n"; }
        }
        onExited: function (code) {
            if (code === 0)
                root._restoreFrom(root._loadBuf);
            root._loadBuf = "";
        }
    }

    Component.onCompleted: loader.running = true

    property bool _persistDirty: false
    property string _persistPayload: ""

    Timer {
        id: persistTimer
        interval: 250
        repeat: false
        onTriggered: root._flushPersist()
    }

    Process {
        id: persister
        stdinEnabled: true
        command: ["sh", "-c",
            "mkdir -p \"$1\" && tmp=\"$2.tmp.$$\" && IFS= read -r data "
            + "&& printf '%s' \"$data\" > \"$tmp\" && mv -f \"$tmp\" \"$2\"",
            "_", root.storeDir, root.storePath]
        onStarted: persister.write(root._persistPayload + "\n")
        onExited: function (code) {
            if (code !== 0)
                console.warn("NotificationStore persist failed with exit", code);
            if (root._persistDirty) {
                root._persistDirty = false;
                root._flushPersist();
            }
        }
    }

    function _persist() {
        persistTimer.restart();
    }

    function _flushPersist() {
        var out = [];
        for (var i = 0; i < root.history.length; i++) {
            var e = root.history[i];
            out.push({
                id: e.id,
                appName: e.appName,
                appIcon: e.appIcon,
                summary: e.summary,
                body: e.body,
                urgency: e.urgency,
                time: e.time
            });
        }
        var json = JSON.stringify(out);
        if (persister.running) {
            root._persistDirty = true;
            return;
        }
        root._persistPayload = json;
        persister.running = true;
    }

    function _restoreFrom(text) {
        var arr;
        try {
            arr = JSON.parse(text);
        } catch (e) {
            return;
        }
        if (!arr || !arr.length)
            return;

        var restored = [];
        for (var i = 0; i < arr.length && restored.length < root.historyLimit; i++) {
            var e = arr[i];
            if (!e || typeof e !== "object")
                continue;
            restored.push({
                key: "r" + i + "-" + (e.time || 0),
                id: -1,
                appName: e.appName || "",
                appIcon: e.appIcon || "",
                summary: e.summary || "",
                body: e.body || "",
                urgency: e.urgency === undefined ? NotificationUrgency.Normal : e.urgency,
                time: e.time || 0,
                live: null
            });
        }
        // Anything that arrived before the load finished stays on top (newest first).
        root.history = root.history.concat(restored);
        if (root.history.length > root.historyLimit)
            root.history = root.history.slice(0, root.historyLimit);
    }

    // ---- helpers ------------------------------------------------------------
    function timeoutFor(urgency) {
        if (urgency === NotificationUrgency.Critical)
            return 0;                      // 0 == stay until dismissed
        if (urgency === NotificationUrgency.Low)
            return root.timeoutLow;
        return root.timeoutNormal;
    }

    // The design tag folds on appName alone: a burst from the same app is one
    // card with a xN counter, even when each message has a different summary.
    function _sameSource(a, b) {
        return a.appName === b.appName;
    }

    function _dismiss(ntf) {
        if (!ntf)
            return;
        try { ntf.dismiss(); } catch (e) {}
    }

    // Resolve a notification icon/image without passing missing bare theme
    // names through Quickshell's image://icon/ provider (which renders a
    // magenta/black checkerboard placeholder).
    function resolveIcon(rawIcon) {
        var raw = String(rawIcon || "").trim();
        if (raw === "")
            return "";
        if (raw.indexOf("file://") === 0
                || raw.indexOf("image://icon//") === 0
                || (raw.indexOf("://") !== -1 && raw.indexOf("image://icon/") !== 0))
            return raw;

        var bare = raw.indexOf("image://icon/") === 0
                 ? raw.slice("image://icon/".length) : raw;
        var qIdx = bare.indexOf("?");
        if (qIdx >= 0)
            bare = bare.slice(0, qIdx);
        bare = bare.trim();
        if (bare === "")
            return "";

        var hit = IconFallback.resolve(bare);
        if (hit !== "")
            return hit;
        if (bare.charAt(0) !== "/" && bare.indexOf("-symbolic") === -1) {
            hit = IconFallback.resolve(bare + "-symbolic");
            if (hit !== "")
                return hit;
        }
        return "";
    }

    // Prefer appIcon; fall back to image (`notify-send -i` / D-Bus image-path
    // or image-data). Works on raw Notification objects, toast entries, and
    // history entries.
    function iconFor(source) {
        if (!source)
            return "";
        var ntf = source.ntf || source.live || null;
        var cands = [];
        if (ntf) {
            if (ntf.appIcon) cands.push(ntf.appIcon);
            if (ntf.image) cands.push(ntf.image);
        }
        if (source.appIcon) cands.push(source.appIcon);
        if (source.image) cands.push(source.image);
        for (var i = 0; i < cands.length; i++) {
            var resolved = root.resolveIcon(cands[i]);
            if (resolved !== "")
                return resolved;
        }
        return "";
    }

    // Prefer appIcon; fall back to a persistable image value (skip ephemeral
    // image://qsimage/... pixmaps and unwrap image://icon/<name>).
    function _persistableIcon(ntf) {
        if (!ntf)
            return "";
        var appIcon = String(ntf.appIcon || "").trim();
        if (appIcon !== "")
            return appIcon;
        var img = String(ntf.image || "").trim();
        if (img === "")
            return "";
        if (img.indexOf("image://icon/") === 0) {
            var bare = img.slice("image://icon/".length);
            var qIdx = bare.indexOf("?");
            if (qIdx >= 0)
                bare = bare.slice(0, qIdx);
            return bare.trim();
        }
        if (img.indexOf("image://") === 0)
            return "";
        return img;
    }

    function _entryFor(ntf) {
        return {
            key: "n" + ntf.id,
            id: ntf.id,
            appName: ntf.appName || "",
            appIcon: root._persistableIcon(ntf),
            summary: ntf.summary || "",
            body: ntf.body || "",
            urgency: ntf.urgency,
            time: Date.now(),
            live: ntf
        };
    }

    function _pushHistory(ntf) {
        var h = root.history.slice();
        var entry = root._entryFor(ntf);
        var found = false;
        for (var i = 0; i < h.length; i++) {
            if (h[i] && h[i].id === ntf.id) {
                // Re-emit of a tracked notification (keepOnReload): keep the
                // original timestamp so the history order does not jump.
                entry.time = h[i].time;
                h[i] = entry;
                found = true;
                break;
            }
        }
        if (!found)
            h.unshift(entry);
        if (h.length > root.historyLimit)
            h.length = root.historyLimit;
        root.history = h;
        root._persist();
    }

    function _onNotificationClosed(closedId) {
        delete root._closedBound[closedId];

        var nextToasts = [];
        var toastChanged = false;
        for (var i = 0; i < root.toasts.length; i++) {
            var e = root.toasts[i];
            if (!e || !e.ntf || e.id === closedId || e.ntf.id === closedId) {
                toastChanged = true;
                continue;
            }
            nextToasts.push(e);
        }
        if (toastChanged)
            root.toasts = nextToasts;

        if (root.lockedQueue.length > 0) {
            var nextLocked = [];
            var lockedChanged = false;
            for (var k = 0; k < root.lockedQueue.length; k++) {
                var ln = root.lockedQueue[k];
                if (!ln || ln.id === closedId) {
                    lockedChanged = true;
                    continue;
                }
                nextLocked.push(ln);
            }
            if (lockedChanged)
                root.lockedQueue = nextLocked;
        }

        // Keep history text intact in Notification Center, just clear the dead live handle.
        var histChanged = false;
        var nextHist = root.history.slice();
        for (var j = 0; j < nextHist.length; j++) {
            var h = nextHist[j];
            if (h && h.id === closedId && h.live) {
                nextHist[j] = {
                    key: h.key,
                    id: h.id,
                    appName: h.appName,
                    appIcon: h.appIcon,
                    summary: h.summary,
                    body: h.body,
                    urgency: h.urgency,
                    time: h.time,
                    live: null
                };
                histChanged = true;
            }
        }
        if (histChanged)
            root.history = nextHist;
    }

    function _watchClosed(ntf) {
        if (!ntf || ntf.id === undefined)
            return;
        var nid = ntf.id;
        if (root._closedBound[nid])
            return;
        root._closedBound[nid] = true;
        try {
            ntf.closed.connect(function () {
                root._onNotificationClosed(nid);
            });
        } catch (e) {}
    }

    // Called from the server's onNotification handler.
    function add(ntf) {
        if (!ntf)
            return;

        // Ignore completely empty ghost notifications with no text at all.
        if (String(ntf.summary || "").trim() === ""
                && String(ntf.body || "").trim() === ""
                && String(ntf.appName || "").trim() === "")
            return;

        // Keep the object alive past the signal handler, otherwise the card's
        // close button would dereference a destroyed QObject.
        ntf.tracked = true;
        root._watchClosed(ntf);

        root._pushHistory(ntf);

        // Locked or do-not-disturb: record only, never show a toast.
        if (LockState.locked || ShellState.locked) {
            root.unreadCount = root.unreadCount + 1;
            var q = root.lockedQueue.slice();
            q.push(ntf);
            // Never let a long lock-up accumulate unbounded references.
            if (q.length > 20)
                q.shift();
            root.lockedQueue = q;
            return;
        }
        if (ShellState.dndEnabled)
            return;

        var list = [];
        for (var p = 0; p < root.toasts.length; p++) {
            if (root.toasts[p] && root.toasts[p].ntf)
                list.push(root.toasts[p]);
        }

        // A re-emit of a tracked notification (keepOnReload on soft reload):
        // same id anywhere in the queue -> bump the stamp, never add a card.
        for (var i = list.length - 1; i >= 0; i--) {
            var e = list[i];
            if (e && e.ntf && e.ntf.id === ntf.id) {
                list[i] = { id: ntf.id, ntf: e.ntf, count: e.count, stamp: Date.now() };
                root.toasts = list;
                return;
            }
        }

        // Consecutive repeats fold into the tail card with a xN counter.
        // Keep the newest notification handle so the latest summary/body show
        // and inline replies stay functional; do not dismiss the previous
        // notification because it remains live in history.
        var tail = list.length > 0 ? list[list.length - 1] : null;
        if (tail && tail.ntf && root._sameSource(tail.ntf, ntf)) {
            list[list.length - 1] = { id: ntf.id, ntf: ntf, count: tail.count + 1, stamp: Date.now() };
            root.toasts = list;
            return;
        }

        list.push({ id: ntf.id, ntf: ntf, count: 1, stamp: Date.now() });

        // Over the visible limit: the extra cards are NOT dismissed. They stay
        // tracked (so the history panel still reaches them) and are collapsed
        // behind a "+N more" chip driven reactively by overflowCount.
        root.toasts = list;
    }

    // ---- activation (clicking a toast / history card) -----------------------
    // Windows and macOS open the sending app when a notification is clicked
    // (or invoke its "default" action), and the notification is consumed.
    // `source` is a toast entry ({ ntf, count, stamp }) or a history entry.
    function activate(source) {
        if (!source)
            return false;
        var ntf = source.ntf || source.live || null;
        var appName = ntf ? String(ntf.appName || "") : String(source.appName || "");
        var desktopEntry = ntf ? String(ntf.desktopEntry || "") : "";

        var invoked = false;
        if (ntf && ntf.actions) {
            for (var i = 0; i < ntf.actions.length; i++) {
                var a = ntf.actions[i];
                if (a && a.identifier === "default") {
                    try { a.invoke(); invoked = true; } catch (e) {}
                    break;
                }
            }
        }
        if (!invoked)
            root._focusApp(desktopEntry, appName);

        var key = String(source.key || "");
        if (ntf && ntf.id !== undefined)
            root.remove(ntf.id);
        if (key === "" && ntf)
            key = "n" + ntf.id;
        if (key !== "")
            root._forget(key);

        root.markRead();
        ShellState.notificationCenterOpen = false;
        return true;
    }

    // Remove one history entry by key without re-dismissing a toast that
    // remove() already handled (double dismiss() is harmless but pointless).
    function _forget(key) {
        var h = root.history.slice();
        for (var i = 0; i < h.length; i++) {
            if (h[i] && h[i].key === key) {
                if (!h[i].live || key.indexOf("n") !== 0)
                    root._dismiss(h[i].live);
                h.splice(i, 1);
                break;
            }
        }
        root.history = h;
        root._persist();
    }

    // Raise/focus the app that sent the notification without moving the
    // pointer (Toplevel.activate() honours misc.focus_on_activate).
    function _focusApp(desktopEntry, appName) {
        var keys = [];
        var de = String(desktopEntry || "").toLowerCase();
        var an = String(appName || "").toLowerCase();
        if (de !== "") keys.push(de);
        if (an !== "" && an !== de) keys.push(an);
        if (keys.length === 0)
            return false;

        var tops = ToplevelManager.toplevels ? ToplevelManager.toplevels.values : null;
        if (!tops)
            return false;
        for (var i = 0; i < tops.length; i++) {
            var t = tops[i];
            if (!t)
                continue;
            var id = String(t.appId || "").toLowerCase();
            var title = String(t.title || "").toLowerCase();
            for (var k = 0; k < keys.length; k++) {
                var key = keys[k];
                if (id === key
                    || (id !== "" && (id.indexOf(key) !== -1 || key.indexOf(id) !== -1))
                    || title.indexOf(key) !== -1) {
                    try { t.activate(); return true; } catch (e) {}
                }
            }
        }
        return false;
    }

    // ---- toast operations ---------------------------------------------------
    function remove(id) {
        var next = [];
        var dismissed = [];
        for (var i = 0; i < root.toasts.length; i++) {
            var item = root.toasts[i];
            if (!item || !item.ntf)
                continue;
            if (item.id === id || item.ntf.id === id) {
                dismissed.push(item.ntf);
                continue;
            }
            next.push(item);
        }
        // Mutate toasts BEFORE calling ntf.dismiss() so the synchronous
        // ntf.closed signal cannot re-enter remove() or see stale entries.
        root.toasts = next;
        for (var j = 0; j < dismissed.length; j++)
            root._dismiss(dismissed[j]);
    }

    function dismissLast() {
        if (root.toasts.length === 0)
            return;
        var last = root.toasts[root.toasts.length - 1];
        var lastId = last ? (last.id !== undefined ? last.id : (last.ntf ? last.ntf.id : -1)) : -1;
        root.remove(lastId);
    }

    function clear() {
        var prev = root.toasts;
        root.toasts = [];
        for (var i = 0; i < prev.length; i++)
            root._dismiss(prev[i] ? prev[i].ntf : null);
    }

    // ---- history operations -------------------------------------------------
    function dismissEntry(key) {
        var h = root.history.slice();
        var live = null;
        for (var i = 0; i < h.length; i++) {
            if (h[i] && h[i].key === key) {
                live = h[i].live;
                h.splice(i, 1);
                break;
            }
        }
        root.history = h;
        root._persist();
        root._dismiss(live);
    }

    function replyTo(key, text) {
        for (var i = 0; i < root.history.length; i++) {
            var e = root.history[i];
            if (e && e.key === key && e.live) {
                try { e.live.sendInlineReply(text); } catch (err) {}
                return true;
            }
        }
        return false;
    }

    function clearHistory() {
        var prev = root.history;
        root.history = [];
        root.unreadCount = 0;
        root._persist();
        for (var i = 0; i < prev.length; i++)
            root._dismiss(prev[i] ? prev[i].live : null);
    }

    function markRead() {
        root.unreadCount = 0;
    }

    // Replays everything that arrived while locked as normal toasts.
    function flushLockedQueue() {
        if (root.lockedQueue.length === 0)
            return 0;
        var q = root.lockedQueue;
        root.lockedQueue = [];
        var shown = 0;
        for (var i = 0; i < q.length; i++) {
            var ntf = q[i];
            if (!ntf)
                continue;
            // add() re-enters the normal toast path (locked is already false)
            // and folds same-id entries instead of duplicating cards.
            root.add(ntf);
            shown += 1;
        }
        root.unreadCount = 0;
        return shown;
    }

    // Lock -> unlock transition drains the queue. Bound to LockState (the
    // authoritative session-lock state) so ShellState cannot be spoofed.
    Connections {
        target: LockState
        function onLockedChanged() {
            if (!LockState.locked)
                root.flushLockedQueue();
        }
    }

    // ---- grouping (for the history panel) -----------------------------------
    // Returns [{ appName, appIcon, iconSource, items: [...] }] preserving newest-first order.
    function groups() {
        var out = [];
        var index = {};
        var h = root.history;
        for (var i = 0; i < h.length; i++) {
            var e = h[i];
            if (!e)
                continue;
            var name = e.appName !== "" ? e.appName : "Other";
            var src = root.iconFor(e);
            if (index[name] === undefined) {
                index[name] = out.length;
                out.push({ appName: name, appIcon: e.appIcon, iconSource: src, items: [] });
            } else if (out[index[name]].iconSource === "" && src !== "") {
                out[index[name]].iconSource = src;
                if (out[index[name]].appIcon === "" && e.appIcon !== "")
                    out[index[name]].appIcon = e.appIcon;
            }
            out[index[name]].items.push(e);
        }
        return out;
    }

    function count() {
        return root.toasts.length;
    }
}
