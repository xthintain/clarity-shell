// ClipboardState.qml — cliphist-backed clipboard history (singleton).
// The cliphist daemon keeps storing entries (wl-paste --watch cliphist store);
// this singleton only reads the list, decodes the selected entry back into the
// Wayland clipboard, and can delete single entries or wipe the database.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    // ---- tunables -----------------------------------------------------------
    readonly property int visibleLimit: 200

    // ---- state --------------------------------------------------------------
    // Each entry: { id: <int>, preview: <string>, binary: <bool>, kind: <string> }
    property var entries: []
    // Highlighted row (index into `filtered`). Return copies this entry, not
    // blindly the newest one.
    property int selectedIndex: 0
    property string query: ""
    property bool loading: false
    property string lastAction: "none"
    property string lastCopied: ""

    readonly property var filtered: {
        if (root.query === "")
            return root.entries;
        var q = root.query.toLowerCase();
        var out = [];
        for (var i = 0; i < root.entries.length; i++) {
            var e = root.entries[i];
            if ((e.preview || "").toLowerCase().indexOf(q) !== -1)
                out.push(e);
        }
        return out;
    }

    readonly property int count: root.entries.length
    readonly property int filteredCount: root.filtered.length

    // Keep the highlight inside the list after a filter / refresh.
    onFilteredCountChanged: {
        if (root.selectedIndex >= root.filteredCount)
            root.selectedIndex = Math.max(0, root.filteredCount - 1);
    }

    function _shellQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    // ---- list ---------------------------------------------------------------
    Process {
        id: lister
        command: ["cliphist", "list"]
        stdout: SplitParser {
            onRead: function (line) { root._buffer.push(line); }
        }
        onExited: function (code) {
            root.loading = false;
            if (code !== 0) {
                root.entries = [];
                root._buffer = [];
                return;
            }
            var out = [];
            var buf = root._buffer;
            for (var i = 0; i < buf.length && out.length < root.visibleLimit; i++) {
                var line = buf[i];
                if (!line)
                    continue;
                var tab = line.indexOf("\t");
                if (tab <= 0)
                    continue;
                var id = parseInt(line.slice(0, tab), 10);
                if (isNaN(id))
                    continue;
                var preview = line.slice(tab + 1);
                var binary = preview.indexOf("[[ binary data") === 0;
                var kind = "text";
                if (binary) {
                    if (preview.indexOf("png") !== -1) kind = "image";
                    else if (preview.indexOf("jpeg") !== -1) kind = "image";
                    else kind = "binary";
                }
                out.push({ id: id, preview: preview, binary: binary, kind: kind });
            }
            root.entries = out;
            root._buffer = [];
        }
    }

    property var _buffer: []

    function refresh() {
        root._buffer = [];
        root.loading = true;
        lister.running = false;
        lister.running = true;
    }

    // ---- actions ------------------------------------------------------------
    // `cliphist decode <id> | wl-copy` puts the entry back on the clipboard.
    Process {
        id: copier
        property int targetId: -1
        command: ["sh", "-c", "true"]
        onExited: function (code) {
            if (code === 0) {
                root.lastAction = "copy:" + copier.targetId;
            } else {
                root.lastAction = "copy-failed:" + copier.targetId;
            }
            // wl-copy feeds the entry back into cliphist (the daemon stores it),
            // so the list is stale until reloaded.
            root.refresh();
        }
    }

    function copy(index) {
        var list = root.filtered;
        var i = (index === undefined || index === null) ? root.selectedIndex : index;
        if (i < 0 || i >= list.length)
            return false;
        var e = list[i];
        if (!e || typeof e.id !== "number" || !isFinite(e.id))
            return false;
        copier.targetId = e.id;
        // Decode to a temp file first so a failed cliphist decode never feeds
        // 0 bytes into wl-copy and wipes the user's clipboard.
        copier.command = ["sh", "-c",
            "tmp=$(mktemp /tmp/clarity-clip.XXXXXX) || exit 1; "
            + "trap 'rm -f \"$tmp\"' EXIT; "
            + "cliphist decode \"$1\" > \"$tmp\" && wl-copy < \"$tmp\"",
            "_", String(e.id)];
        copier.running = false;
        copier.running = true;
        root.lastCopied = e.preview;
        return true;
    }

    property var _deleteQueue: []

    Process {
        id: deleter
        property int targetId: -1
        command: ["sh", "-c", "true"]
        onExited: function (code) {
            var id = deleter.targetId;
            deleter.targetId = -1;
            root.lastAction = code === 0 ? "delete:" + id
                                         : "delete-failed:" + id;
            if (root._deleteQueue.length > 0) {
                root._drainDeleteQueue();
            } else {
                root.refresh();
            }
        }
    }

    function _drainDeleteQueue() {
        if (deleter.running || root._deleteQueue.length === 0)
            return;
        var id = root._deleteQueue.shift();
        deleter.targetId = id;
        deleter.command = ["sh", "-c",
            "cliphist list | awk -F'\\t' -v id=\"$1\" '$1 == id' | cliphist delete",
            "_", String(id)];
        deleter.running = true;
    }

    function remove(index) {
        var list = root.filtered;
        if (index < 0 || index >= list.length)
            return false;
        var e = list[index];
        if (!e || typeof e.id !== "number" || !isFinite(e.id))
            return false;
        var id = e.id;
        // Optimistically remove from the UI list so rapid deletes target the next row.
        var nextEntries = [];
        for (var i = 0; i < root.entries.length; i++) {
            if (root.entries[i] && root.entries[i].id !== id)
                nextEntries.push(root.entries[i]);
        }
        root.entries = nextEntries;
        if (deleter.targetId !== id && root._deleteQueue.indexOf(id) === -1)
            root._deleteQueue.push(id);
        root._drainDeleteQueue();
        return true;
    }

    Process {
        id: wiper
        command: ["cliphist", "wipe"]
        onExited: function (code) {
            root.lastAction = code === 0 ? "wipe" : "wipe-failed";
            root.refresh();
        }
    }

    function wipe() {
        wiper.running = false;
        wiper.running = true;
    }

    function setQuery(text) {
        root.query = text ? text : "";
        root.selectedIndex = 0;
    }

    // Moves the highlight inside the filtered list (wraps around).
    function moveSelection(delta) {
        var n = root.filteredCount;
        if (n <= 0) {
            root.selectedIndex = 0;
            return 0;
        }
        root.selectedIndex = ((root.selectedIndex + delta) % n + n) % n;
        return root.selectedIndex;
    }

    function selectIndex(i) {
        var n = root.filteredCount;
        if (n <= 0) {
            root.selectedIndex = 0;
            return 0;
        }
        root.selectedIndex = Math.max(0, Math.min(n - 1, i));
        return root.selectedIndex;
    }

    // ---- probing ------------------------------------------------------------
    function snapshot() {
        return JSON.stringify({
            count: root.count,
            filtered: root.filteredCount,
            query: root.query,
            selected: root.selectedIndex,
            loading: root.loading,
            lastAction: root.lastAction,
            first: root.entries.length > 0 ? root.entries[0].preview : ""
        });
    }
}
