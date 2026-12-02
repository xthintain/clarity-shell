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
    // Each toast entry: { ntf: <Notification>, count: <int>, stamp: <ms> }
    // NOTE: do not declare `signal toastsChanged()` — `property var toasts`
    // already generates it and redeclaring is an illegal override.
    property var toasts: []

    // How many queued toasts are folded behind the "+N more" chip. Recomputed
    // on every add/remove; the toast stack renders the chip when it is > 0.
    property int overflowCount: 0

    // The first `maxToasts` entries, i.e. what the stack actually draws.
    readonly property var visibleToasts: root.toasts.length > root.maxToasts
                                         ? root.toasts.slice(0, root.maxToasts)
                                         : root.toasts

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

    function _shellQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function _persist() {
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
        Quickshell.execDetached(["sh", "-c",
            "mkdir -p " + root._shellQuote(root.storeDir)
            + " && printf '%s' " + root._shellQuote(json)
            + " > " + root._shellQuote(root.storePath)]);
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
        // Anything that arrived before the load finished stays on top.
        root.history = restored.concat(root.history);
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

    function _entryFor(ntf) {
        return {
            key: "n" + ntf.id,
            id: ntf.id,
            appName: ntf.appName || "",
            appIcon: ntf.appIcon || "",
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

    // Called from the server's onNotification handler.
    function add(ntf) {
        if (!ntf)
            return;

        // Keep the object alive past the signal handler, otherwise the card's
        // close button would dereference a destroyed QObject.
        ntf.tracked = true;

        root._pushHistory(ntf);

        // Locked or do-not-disturb: record only, never show a toast.
        if (ShellState.locked) {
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

        var list = root.toasts.slice();

        // A re-emit of a tracked notification (keepOnReload on soft reload):
        // same id anywhere in the queue -> bump the stamp, never add a card.
        for (var i = list.length - 1; i >= 0; i--) {
            var e = list[i];
            if (e && e.ntf && e.ntf.id === ntf.id) {
                list[i] = { ntf: e.ntf, count: e.count, stamp: Date.now() };
                root.toasts = list;
                return;
            }
        }

        // Consecutive repeats fold into the tail card with a xN counter.
        var tail = list.length > 0 ? list[list.length - 1] : null;
        if (tail && tail.ntf && root._sameSource(tail.ntf, ntf)) {
            if (tail.ntf !== ntf)
                root._dismiss(ntf);
            list[list.length - 1] = { ntf: tail.ntf, count: tail.count + 1, stamp: Date.now() };
            root.toasts = list;
            return;
        }

        list.push({ ntf: ntf, count: 1, stamp: Date.now() });

        // Over the visible limit: the extra cards are NOT dismissed. They stay
        // tracked (so the history panel still reaches them) and are collapsed
        // behind a "+N more" chip that the toast stack renders.
        root.overflowCount = Math.max(0, list.length - root.maxToasts);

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
        var list = root.toasts.slice();
        for (var i = 0; i < list.length; i++) {
            if (list[i].ntf && list[i].ntf.id === id) {
                root._dismiss(list[i].ntf);
                list.splice(i, 1);
                break;
            }
        }
        root.overflowCount = Math.max(0, list.length - root.maxToasts);
        root.toasts = list;
    }

    function dismissLast() {
        if (root.toasts.length === 0)
            return;
        root.remove(root.toasts[root.toasts.length - 1].ntf.id);
    }

    function clear() {
        for (var i = 0; i < root.toasts.length; i++)
            root._dismiss(root.toasts[i].ntf);
        root.toasts = [];
        root.overflowCount = 0;
    }

    // ---- history operations -------------------------------------------------
    function dismissEntry(key) {
        var h = root.history.slice();
        for (var i = 0; i < h.length; i++) {
            if (h[i] && h[i].key === key) {
                root._dismiss(h[i].live);
                h.splice(i, 1);
                break;
            }
        }
        root.history = h;
        root._persist();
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
        for (var i = 0; i < root.history.length; i++)
            root._dismiss(root.history[i].live);
        root.history = [];
        root.unreadCount = 0;
        root._persist();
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

    // Lock -> unlock transition drains the queue. Declared here (not in
    // shell.qml) so the store owns its own lifecycle.
    Connections {
        target: ShellState
        function onLockedChanged() {
            if (!ShellState.locked)
                root.flushLockedQueue();
        }
    }

    // ---- grouping (for the history panel) -----------------------------------
    // Returns [{ appName, appIcon, items: [...] }] preserving newest-first order.
    function groups() {
        var out = [];
        var index = {};
        var h = root.history;
        for (var i = 0; i < h.length; i++) {
            var e = h[i];
            if (!e)
                continue;
            var name = e.appName !== "" ? e.appName : "Other";
            if (index[name] === undefined) {
                index[name] = out.length;
                out.push({ appName: name, appIcon: e.appIcon, items: [] });
            }
            out[index[name]].items.push(e);
        }
        return out;
    }

    function count() {
        return root.toasts.length;
    }
}
